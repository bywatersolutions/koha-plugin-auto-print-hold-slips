#!/usr/bin/perl

use Modern::Perl;
use utf8;

use Test::More;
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
        branchname => 'Test Item Holding Library',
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

    my ($enabled, $printers) = @_;

    $plugin->store_data({
        configuration => encode_json({
            enabled  => $enabled,
            printers => $printers,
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
        homebranch    => $holding->branchcode,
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
        'pickup@example.invalid',
        'Email routed to pickup library printer'
    );

    isnt(
        $message->to_address,
        'home@example.invalid',
        'Patron home library printer not selected'
    );

    isnt(
        $message->to_address,
        'holding@example.invalid',
        'Item holding library printer not selected'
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
        'pickup@example.invalid',
        'Correct pickup library printer'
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

        like(
            $attachments[0]->body,
            qr/Title-level hold/,
            'Title-level slip generated'
        );

        unlike(
            $attachments[0]->body,
            qr/Barcode:/,
            'Barcode omitted from title-level slip'
        );
    }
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

subtest 'Pickup library has no configured printer' => sub {

    my %other_printers = %printers;

    delete $other_printers{$pickup->branchcode};

    set_configuration(1, \%other_printers);

    my $reserve_id = place_test_hold(1);

    ok($reserve_id, 'Hold placement still succeeds');

    return unless $reserve_id;

    push @created_holds, $reserve_id;

    is(
        queued_messages($reserve_id)->count,
        0,
        'No email queued for unconfigured pickup library'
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
