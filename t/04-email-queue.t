#!/usr/bin/perl

use Modern::Perl;
use utf8;

use Test::More;
use Test::MockModule;
use Email::MIME;
use Encode qw(encode);

use Koha::Database;
use Koha::Notice::Messages;

use t::lib::TestBuilder;

use Koha::Plugin::Com::ByWaterSolutions::AutoPrintHoldSlips;

my $schema  = Koha::Database->new->schema;
my $guard   = $schema->txn_scope_guard;
my $builder = t::lib::TestBuilder->new;

my $class =
    'Koha::Plugin::Com::ByWaterSolutions::AutoPrintHoldSlips';

my $plugin = bless {}, $class;

my $library = $builder->build_object({
    class => 'Koha::Libraries',
    value => {
        branchname => 'Test Pickup Library',
        branchemail => 'library@example.invalid',
        branchreturnpath => 'library@example.invalid',
    },
});

my $holding = $builder->build_object({
    class => 'Koha::Libraries',
    value => {
        branchname       => 'Test Holding Library',
        branchemail      => 'holding@example.invalid',
        branchreturnpath => 'holding@example.invalid',
    },
});

my $patron = $builder->build_object({
    class => 'Koha::Patrons',
});

my $biblio = $builder->build_sample_biblio({
    title  => 'Café & Books',
    author => 'Test Author',
});

my $item = $builder->build_sample_item({
    biblionumber  => $biblio->biblionumber,
    homebranch    => $library->branchcode,
    holdingbranch => $holding->branchcode,
});

my $hold = $builder->build_object({
    class => 'Koha::Holds',
    value => {
        borrowernumber  => $patron->borrowernumber,
        biblionumber    => $biblio->biblionumber,
        branchcode      => $library->branchcode,
        itemnumber      => $item->itemnumber,
        item_level_hold => 1,
    },
});

my $printer = 'printer@example.invalid';

my $html = <<'HTML';
<!DOCTYPE html>
<html lang="en">
<head>
    <meta charset="UTF-8">
    <title>Hold request</title>
</head>
<body>
    <p>Café &amp; Books</p>
    <p>Español — 日本語</p>
</body>
</html>
HTML

my $message_id;

subtest 'Queue hold slip email' => sub {

    $message_id = $plugin->_queue_hold_slip(
        $hold,
        $printer,
        $html
    );

    ok($message_id, 'Message successfully queued');
};

BAIL_OUT('Unable to create queued message')
    unless $message_id;

my $message = Koha::Notice::Messages->find($message_id);

BAIL_OUT('Queued message not found')
    unless $message;

subtest 'Queued message metadata' => sub {

    is(
        $message->letter_code,
        'AUTO_PRINT_HOLD_SLIP',
        'Correct notice code'
    );

    is(
        $message->message_transport_type,
        'email',
        'Email transport selected'
    );

    is(
        $message->status,
        'pending',
        'Message awaiting delivery'
    );

    is(
        $message->to_address,
        $printer,
        'Correct printer recipient'
    );

    is(
        $message->from_address,
        $holding->from_email_address,
        'Holding library sender selected'
    );

    ok(
        !defined $message->borrowernumber,
        'Message is not associated with patron'
    );

    is(
        $message->subject,
        'Hold request ' . $hold->reserve_id,
        'Subject includes hold number'
    );

    is(
        $message->content_type,
        'message/rfc822',
        'Serialized MIME message stored'
    );
};

subtest 'HTML attachment and UTF-8 encoding' => sub {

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
        'Exactly one attachment'
    );

    return unless @attachments == 1;

    my $attachment = $attachments[0];

    is(
        $attachment->filename,
        'hold-slip-' . $hold->reserve_id . '.html',
        'Correct HTML attachment filename'
    );

    like(
        $attachment->content_type,
        qr{^text/html\b}i,
        'Correct attachment media type'
    );

    like(
        $attachment->header('Content-Disposition'),
        qr{^attachment\b}i,
        'Attachment disposition specified'
    );

    is(
        $attachment->body,
        encode('UTF-8', $html),
        'HTML attachment preserves exact UTF-8 content'
    );
};

subtest 'Queue insertion failure' => sub {

    my $mock = Test::MockModule->new($class);

    $mock->mock(
        EnqueueLetter => sub {
            return undef;
        }
    );

    ok(
        !defined $plugin->_queue_hold_slip(
            $hold,
            $printer,
            $html
        ),
        'Failed queue insertion returns no message ID'
    );

    $mock->unmock_all;
};

undef $guard;

subtest 'Temporary message rolled back' => sub {

    ok(
        !Koha::Notice::Messages->find($message_id),
        'Test message removed by transaction rollback'
    );
};

done_testing;
