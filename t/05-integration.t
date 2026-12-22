#!/usr/bin/perl

use Modern::Perl;
use utf8;

use Test::More;
use Test::MockModule;

use C4::Letters qw(SendQueuedMessages);
use Koha::Email;
use t::lib::Mocks;
use Email::MIME;
use JSON qw(encode_json);

use C4::Reserves qw(AddReserve);

use Koha::Database;
use Koha::Holds;
use Koha::Plugins;
use Koha::Notice::Messages;
use Koha::Notice::Templates;

use t::lib::TestBuilder;

my $class =
    'Koha::Plugin::Com::ByWaterSolutions::AutoPrintHoldSlips';

my @plugins = Koha::Plugins->new->GetPlugins({
    method => 'after_hold_action',
});

my ($plugin) = grep {
    ref($_) eq $class
} @plugins;

unless ($plugin) {
    plan skip_all =>
        'Auto Print Hold Slips must be installed and enabled';
}

my $original_config =
    $plugin->retrieve_data('configuration');

my $schema  = Koha::Database->new->schema;
my $guard   = $schema->txn_scope_guard;
my $builder = t::lib::TestBuilder->new;

my $home = $builder->build_object({
    class => 'Koha::Libraries',
    value => {
        branchname => 'Test Patron Home Library',
    },
});

my $holding = $builder->build_object({
    class => 'Koha::Libraries',
    value => {
        branchname       => 'Test Item Holding Library',
        branchemail      => 'sender@example.invalid',
        branchreturnpath => 'sender@example.invalid',
    },
});

my $pickup = $builder->build_object({
    class => 'Koha::Libraries',
    value => {
        branchname => 'Test Hold Pickup Library',
    },
});

my $patron = $builder->build_object({
    class => 'Koha::Patrons',
    value => {
        branchcode => $home->branchcode,
    },
});

my %printers = (
    $home->branchcode    => 'home@example.invalid',
    $holding->branchcode => 'holding@example.invalid',
    $pickup->branchcode  => 'pickup@example.invalid',
);

# Use the plugin's default notice for deterministic testing.
# Any existing customization is restored by rollback.

my $notice = Koha::Notice::Templates->search({
    module                 => 'circulation',
    code                   => 'AUTO_PRINT_HOLD_SLIP',
    branchcode             => '',
    message_transport_type => 'print',
    lang                   => 'default',
})->next;

BAIL_OUT('Default hold slip notice not installed')
    unless $notice;

$notice->content(
    $plugin->_default_notice_content
)->store;

sub set_configuration {

    my ($enabled, $printers, $delivery_method) = @_;

    $delivery_method //= 'queued';

    $plugin->store_data({
        configuration => encode_json({
            enabled         => $enabled,
            delivery_method => $delivery_method,
            printers        => $printers,
        }),
    });
}

sub place_test_hold {

    my ($item_level) = @_;

    my $biblio = $builder->build_sample_biblio({
        title  => 'Integration Test Café & Books',
        author => 'Integration Test Author',
    });

    my $item = $builder->build_sample_item({
        biblionumber  => $biblio->biblionumber,
        homebranch    => $home->branchcode,
        holdingbranch => $holding->branchcode,
    });

    my $reserve_id = AddReserve({
        branchcode     => $pickup->branchcode,
        borrowernumber => $patron->borrowernumber,
        biblionumber   => $biblio->biblionumber,
        itemnumber     => $item_level
            ? $item->itemnumber
            : undef,
        priority       => 1,
    });

    return $reserve_id;
}

sub queued_messages {

    my ($reserve_id) = @_;

    return Koha::Notice::Messages->search({
        letter_code => 'AUTO_PRINT_HOLD_SLIP',
        subject     => "Hold request $reserve_id",
    });
}

my @created_holds;
my @created_messages;

set_configuration(1, \%printers);

subtest 'Item-level hold placement' => sub {

    my $reserve_id = place_test_hold(1);

    ok($reserve_id, 'Hold successfully placed');

    return unless $reserve_id;

    push @created_holds, $reserve_id;

    my $hold = Koha::Holds->find($reserve_id);

    ok($hold, 'Hold exists in database');

    is(
        $hold->item_level_hold,
        1,
        'Item-level hold created'
    );

    is(
        $hold->branchcode,
        $pickup->branchcode,
        'Correct pickup library'
    );

    my $messages = queued_messages($reserve_id);

    is(
        $messages->count,
        1,
        'Exactly one email queued'
    );

    my $message = $messages->next;

    return unless $message;

    push @created_messages, $message->message_id;

    is(
        $message->to_address,
        'holding@example.invalid',
        'Email routed to holding library printer'
    );

    isnt(
        $message->to_address,
        'home@example.invalid',
        'Patron home library printer not selected'
    );

    isnt(
        $message->to_address,
        'pickup@example.invalid',
        'Hold pickup library printer not selected'
    );

    is(
        $message->status,
        'pending',
        'Email awaiting delivery'
    );

    my $mime = Email::MIME->new($message->content);

    my @attachments;

    $mime->walk_parts(sub {

        my ($part) = @_;

        push @attachments, $part
            if defined $part->filename;
    });

    is(
        scalar @attachments,
        1,
        'Exactly one attachment generated'
    );

    if (@attachments == 1) {

        is(
            $attachments[0]->filename,
            "hold-slip-$reserve_id.html",
            'Correct attachment filename'
        );

        like(
            $attachments[0]->body,
            qr/Item-level hold/,
            'Item-level slip generated'
        );
    }
};

subtest 'Immediate email delivery' => sub {

    t::lib::Mocks::mock_preference('SendAllEmailsTo', '');
    t::lib::Mocks::mock_preference('NoticeBcc', '');

    my @sent_emails;

    my $email_mock = Test::MockModule->new('Koha::Email');

    $email_mock->mock(
        send_or_die => sub {
            my ($email) = @_;

            push @sent_emails, {
                to      => $email->email->header('To'),
                subject => $email->email->header('Subject'),
            };

            return 1;
        }
    );

    # Create a separate pending message to ensure immediate
    # delivery does not process other queued messages.

    set_configuration(1, \%printers, 'queued');

    my $queued_hold_id = place_test_hold(1);

    ok($queued_hold_id, 'Separate queued hold created');
    return unless $queued_hold_id;

    push @created_holds, $queued_hold_id;

    my $pending = queued_messages($queued_hold_id)->next;

    ok($pending, 'Separate pending message exists');
    return unless $pending;

    push @created_messages, $pending->message_id;

    is($pending->status, 'pending', 'Queued message pending');
    is(scalar @sent_emails, 0, 'Queued delivery does not send');

    # Switch to immediate delivery.

    set_configuration(1, \%printers, 'immediate');

    my $reserve_id = place_test_hold(1);

    ok($reserve_id, 'Immediate delivery hold placed');
    return unless $reserve_id;

    push @created_holds, $reserve_id;

    my $messages = queued_messages($reserve_id);

    is($messages->count, 1, 'Exactly one message created');

    my $message = $messages->next;

    ok($message, 'Immediate delivery message exists');
    return unless $message;

    push @created_messages, $message->message_id;

    is(
        $message->status,
        'sent',
        'Message marked sent during hold placement'
    );

    is(
        scalar @sent_emails,
        1,
        'Exactly one email sent immediately'
    );

    is(
        $sent_emails[0]->{to},
        'holding@example.invalid',
        'Email delivered to holding library printer'
    );

    is(
        $sent_emails[0]->{subject},
        "Hold request $reserve_id",
        'Correct hold slip delivered'
    );

    is(
        Koha::Notice::Messages->find(
            $pending->message_id
        )->status,
        'pending',
        'Unrelated queued message remains pending'
    );

    # Attempt to process the already delivered message again.

    my $processed = SendQueuedMessages({
        message_id => $message->message_id,
    });

    is($processed, 0, 'Already sent message skipped');

    is(
        scalar @sent_emails,
        1,
        'Already sent message not delivered again'
    );

    set_configuration(1, \%printers, 'queued');
};

subtest 'Title-level hold placement' => sub {

    my $reserve_id = place_test_hold(0);

    ok($reserve_id, 'Title-level hold successfully placed');

    return unless $reserve_id;

    push @created_holds, $reserve_id;

    my $hold = Koha::Holds->find($reserve_id);

    is(
        $hold->item_level_hold,
        0,
        'Title-level hold created'
    );

    ok(
        !defined $hold->itemnumber,
        'No specific item assigned'
    );

    is(
        queued_messages($reserve_id)->count,
        0,
        'Title-level hold does not generate a printer email'
    );
};

subtest 'Automatic printing disabled' => sub {

    set_configuration(0, \%printers);

    my $reserve_id = place_test_hold(1);

    ok($reserve_id, 'Hold placement still succeeds');

    return unless $reserve_id;

    push @created_holds, $reserve_id;

    is(
        queued_messages($reserve_id)->count,
        0,
        'No email queued when printing disabled'
    );
};

subtest 'Holding library has no configured printer' => sub {

    my %other_printers = %printers;

    delete $other_printers{$holding->branchcode};

    set_configuration(1, \%other_printers);

    my $reserve_id = place_test_hold(1);

    ok($reserve_id, 'Hold placement still succeeds');

    return unless $reserve_id;

    push @created_holds, $reserve_id;

    is(
        queued_messages($reserve_id)->count,
        0,
        'No email queued for unconfigured holding library'
    );
};

undef $guard;

subtest 'Transaction rollback and configuration restoration' => sub {

    foreach my $reserve_id (@created_holds) {

        ok(
            !Koha::Holds->find($reserve_id),
            "Temporary hold $reserve_id removed"
        );
    }

    foreach my $message_id (@created_messages) {

        ok(
            !Koha::Notice::Messages->find($message_id),
            "Temporary message $message_id removed"
        );
    }

    is(
        $plugin->retrieve_data('configuration'),
        $original_config,
        'Original plugin configuration restored'
    );
};

done_testing;
