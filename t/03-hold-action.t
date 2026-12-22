#!/usr/bin/perl

use Modern::Perl;

use Test::More;
use Test::MockModule;

use Koha::Plugin::Com::ByWaterSolutions::AutoPrintHoldSlips;

{
    package Local::TestHold;

    sub new {
        return bless {}, shift;
    }

    sub reserve_id {
        return 123;
    }

    sub branchcode {
        return 'FFL';
    }

    sub item_level_hold {
        return 1;
    }

    sub item {
        return Local::TestItem->new;
    }
}

{
    package Local::TestItem;

    sub new {
        return bless {}, shift;
    }

    sub holdingbranch {
        return 'CPL';
    }
}

my $class =
    'Koha::Plugin::Com::ByWaterSolutions::AutoPrintHoldSlips';

my $plugin = bless {}, $class;
my $hold   = Local::TestHold->new;

my $mock = Test::MockModule->new($class);

my $calls = 0;

$mock->mock(
    _process_hold => sub {
        $calls++;
        return 456;
    }
);

subtest 'Malformed hook arguments' => sub {

    my @invalid = (
        undef,
        'invalid',
        [],
        {},
        { action => 'place' },
        { action => 'place', payload => undef },
        { action => 'place', payload => 'invalid' },
        { action => 'place', payload => [] },
        { action => 'place', payload => {} },
    );

    $calls = 0;

    foreach my $params (@invalid) {

        my $result;

        my $success = eval {
            $result = $plugin->after_hold_action($params);
            1;
        };

        ok($success, 'Malformed arguments do not throw');
        ok(!defined $result, 'Malformed arguments ignored');
    }

    is($calls, 0, 'No holds processed');
};

subtest 'Non-placement actions' => sub {

    $calls = 0;

    foreach my $action (
        qw(cancel waiting suspend resume transfer fill processing)
    ) {
        my $result = $plugin->after_hold_action({
            action  => $action,
            payload => { hold => $hold },
        });

        ok(
            !defined $result,
            "Ignores $action action"
        );
    }

    is($calls, 0, 'No holds processed');
};

subtest 'Placement action' => sub {

    $calls = 0;

    my $result = $plugin->after_hold_action({
        action  => 'place',
        payload => { hold => $hold },
    });

    is($result, 456, 'Returns queued message ID');
    is($calls, 1, 'Processes hold placement once');
};

$mock->unmock_all;

my $config;
my $rendered_html;
my $render_calls = 0;
my $queue_calls = 0;
my $queue_result = 456;
my @queue_args;

$mock->mock(
    _get_config => sub {
        return $config;
    }
);

$mock->mock(
    _render_hold_slip => sub {
        $render_calls++;
        return $rendered_html;
    }
);

$mock->mock(
    _queue_hold_slip => sub {
        my ( $self, @args ) = @_;

        $queue_calls++;
        @queue_args = @args;

        return $queue_result;
    }
);

subtest 'Automatic printing disabled' => sub {

    $config = {
        enabled  => 0,
        printers => {
            CPL => 'printer@example.invalid',
        },
    };

    $render_calls = 0;
    $queue_calls = 0;

    ok(
        !defined $plugin->_process_hold($hold),
        'Disabled configuration ignored'
    );

    is($render_calls, 0, 'No slip rendered');
    is($queue_calls, 0, 'No email queued');
};

subtest 'Holding library has no configured printer' => sub {

    $config = {
        enabled  => 1,
        printers => {
            FFL => 'fairfield@example.invalid',
        },
    };

    $render_calls = 0;
    $queue_calls = 0;

    ok(
        !defined $plugin->_process_hold($hold),
        'Unconfigured holding library ignored'
    );

    is($render_calls, 0, 'No slip rendered');
    is($queue_calls, 0, 'No email queued');
};

subtest 'Invalid configured printer address' => sub {

    $config = {
        enabled  => 1,
        printers => {
            CPL => 'invalid-address',
        },
    };

    $render_calls = 0;
    $queue_calls = 0;

    ok(
        !defined $plugin->_process_hold($hold),
        'Invalid printer address ignored'
    );

    is($render_calls, 0, 'No slip rendered');
    is($queue_calls, 0, 'No email queued');
};

subtest 'Valid holding library printer routing' => sub {

    $config = {
        enabled  => 1,
        printers => {
            CPL => 'centerville@example.invalid',
            FFL => 'fairfield@example.invalid',
        },
    };

    $rendered_html = '<html>Test hold slip</html>';
    $render_calls = 0;
    $queue_calls = 0;
    $queue_result = 456;

    is(
        $plugin->_process_hold($hold),
        456,
        'Returns queued message ID'
    );

    is($render_calls, 1, 'Slip rendered once');
    is($queue_calls, 1, 'Email queued once');

    is(
        $queue_args[0],
        $hold,
        'Correct hold passed to queue'
    );

    is(
        $queue_args[1],
        'centerville@example.invalid',
        'Holding library printer selected'
    );

    is(
        $queue_args[2],
        $rendered_html,
        'Rendered HTML passed to queue'
    );
};

subtest 'Slip rendering failure' => sub {

    $render_calls = 0;
    $queue_calls = 0;

    foreach my $content (undef, '', '   ') {

        $rendered_html = $content;

        ok(
            !defined $plugin->_process_hold($hold),
            'Missing or empty slip ignored'
        );
    }

    is($render_calls, 3, 'Rendering attempted');
    is($queue_calls, 0, 'No invalid slips queued');
};

subtest 'Queue failure' => sub {

    $rendered_html = '<html>Test hold slip</html>';
    $queue_result = undef;
    $queue_calls = 0;

    ok(
        !defined $plugin->_process_hold($hold),
        'Queue failure returns no message ID'
    );

    is($queue_calls, 1, 'Queue attempted once');
};

subtest 'Ineligible holds do not generate slips' => sub {

    my $hold_mock = Test::MockModule->new('Local::TestHold', no_auto => 1);
    my $item_mock = Test::MockModule->new('Local::TestItem', no_auto => 1);

    $config = {
        enabled         => 1,
        delivery_method => 'queued',
        printers        => {
            CPL => 'printer@example.invalid',
        },
    };

    $render_calls = 0;
    $queue_calls = 0;

    $hold_mock->mock(item_level_hold => sub { return 0; });

    ok(
        !defined $plugin->_process_hold($hold),
        'Title-level hold with assigned item ignored'
    );

    $hold_mock->mock(item_level_hold => sub { return 1; });
    $hold_mock->mock(item => sub { return undef; });

    ok(
        !defined $plugin->_process_hold($hold),
        'Hold without an item ignored'
    );

    $hold_mock->unmock('item');

    $item_mock->mock(holdingbranch => sub { return undef; });

    ok(
        !defined $plugin->_process_hold($hold),
        'Item without holding library ignored'
    );

    is($render_calls, 0, 'No ineligible slips rendered');
    is($queue_calls, 0, 'No ineligible emails queued');

    $hold_mock->unmock_all;
    $item_mock->unmock_all;
};

subtest 'Configurable email delivery' => sub {

    my @sent_ids;

    $mock->mock(
        _send_hold_slip => sub {
            my ( $self, $message_id ) = @_;
            push @sent_ids, $message_id;
            return 1;
        }
    );

    $config = {
        enabled         => 1,
        delivery_method => 'queued',
        printers        => {
            CPL => 'printer@example.invalid',
        },
    };

    $rendered_html = '<html>Test hold slip</html>';
    $queue_result = 456;

    is(
        $plugin->_process_hold($hold),
        456,
        'Queued delivery returns message ID'
    );

    is(scalar @sent_ids, 0, 'No immediate send');

    $config->{delivery_method} = 'immediate';

    is(
        $plugin->_process_hold($hold),
        456,
        'Immediate delivery returns message ID'
    );

    is_deeply(
        \@sent_ids,
        [456],
        'Only newly queued message sent immediately'
    );

    $queue_result = undef;

    ok(
        !defined $plugin->_process_hold($hold),
        'Queue failure returns no message ID'
    );

    is(
        scalar @sent_ids,
        1,
        'Queue failure does not trigger another send'
    );

    $queue_result = 456;

    $mock->unmock('_send_hold_slip');
};

subtest 'Immediate delivery uses Koha message API' => sub {

    my @calls;

    $mock->mock(
        SendQueuedMessages => sub {
            push @calls, shift;
            return 1;
        }
    );

    is(
        $plugin->_send_hold_slip(456),
        1,
        'Successful delivery reported'
    );

    is_deeply(
        \@calls,
        [{ message_id => 456 }],
        'Only the requested message is processed'
    );

    $mock->mock(
        SendQueuedMessages => sub {
            die 'Simulated SMTP exception';
        }
    );

    my $success = eval {
        $plugin->_send_hold_slip(456);
        1;
    };

    ok($success, 'Delivery exception contained');

    $mock->unmock('SendQueuedMessages');
};

subtest 'Processing exception does not interrupt hold placement' => sub {

    $mock->mock(
        _process_hold => sub {
            die "Simulated processing failure";
        }
    );

    my $result;

    my $success = eval {
        $result = $plugin->after_hold_action({
            action  => 'place',
            payload => { hold => $hold },
        });

        1;
    };

    ok($success, 'Processing exception contained');
    ok(!defined $result, 'No message ID returned');

    $mock->unmock('_process_hold');
};

$mock->unmock_all;

done_testing;
