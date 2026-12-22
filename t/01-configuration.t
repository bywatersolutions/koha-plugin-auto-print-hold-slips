#!/usr/bin/perl

use Modern::Perl;

use Test::More;
use Test::MockModule;
use JSON qw(encode_json);

use Koha::Plugin::Com::ByWaterSolutions::AutoPrintHoldSlips;

my $class =
    'Koha::Plugin::Com::ByWaterSolutions::AutoPrintHoldSlips';

my $plugin = bless {}, $class;

my $mock = Test::MockModule->new($class);

subtest 'Default configuration' => sub {

    $mock->mock(
        retrieve_data => sub { return undef; }
    );

    my $config = $plugin->_get_config;

    is(
        $config->{enabled},
        0,
        'Automatic printing is disabled by default'
    );

    is(
        $config->{delivery_method},
        'queued',
        'Queued delivery is the default'
    );

    is_deeply(
        $config->{printers},
        {},
        'No printers configured by default'
    );
};

subtest 'Stored configuration' => sub {

    my $expected = {
        enabled         => 1,
        delivery_method => 'immediate',
        printers        => {
            CPL => 'centerville@example.invalid',
            FFL => 'fairfield@example.invalid',
        },
    };

    $mock->mock(
        retrieve_data => sub {
            return encode_json($expected);
        }
    );

    is_deeply(
        $plugin->_get_config,
        $expected,
        'Stored configuration is decoded correctly'
    );
};

subtest 'Legacy configuration compatibility' => sub {

    $mock->mock(
        retrieve_data => sub {
            return encode_json({
                enabled => 1,
                printers => {
                    CPL => 'printer@example.invalid',
                },
            });
        }
    );

    my $config = $plugin->_get_config;

    is(
        $config->{delivery_method},
        'queued',
        'Legacy configuration defaults to queued delivery'
    );

    is($config->{enabled}, 1, 'Enabled setting preserved');

    is(
        $config->{printers}->{CPL},
        'printer@example.invalid',
        'Existing printer configuration preserved'
    );
};

subtest 'Invalid stored delivery method' => sub {

    $mock->mock(
        retrieve_data => sub {
            return encode_json({
                enabled         => 1,
                delivery_method => 'invalid',
                printers        => {},
            });
        }
    );

    is(
        $plugin->_get_config->{delivery_method},
        'queued',
        'Invalid delivery method defaults to queued'
    );
};

subtest 'Valid printer email addresses' => sub {

    my @valid = (
        'printer@example.invalid',
        'library.printer@example.invalid',
        'printer+holds@example.invalid',
        'printer@subdomain.example.invalid',
        'Printer@example.invalid',
    );

    foreach my $email (@valid) {
        ok(
            $plugin->_valid_printer_email($email),
            "Accepts $email"
        );
    }
};

subtest 'Invalid printer email addresses' => sub {

    my @invalid = (
        [ undef, 'Undefined address' ],
        [ '', 'Empty address' ],
        [ 'printer', 'Missing domain' ],
        [ '@example.invalid', 'Missing local part' ],
        [ 'printer@', 'Incomplete domain' ],
        [ 'printer one@example.invalid', 'Embedded space' ],
        [
            'one@example.invalid,two@example.invalid',
            'Multiple addresses'
        ],
        [
            'Printer <printer@example.invalid>',
            'Display name'
        ],
        [
            "printer\@example.invalid\n",
            'Newline character'
        ],
        [
            "printer\@example.invalid\r",
            'Carriage return'
        ],
        [
            "printer\@example.invalid\r\n"
                . "Bcc: other\@example.invalid",
            'Header injection attempt'
        ],
        [
            ('a' x 255) . '@example.invalid',
            'Address exceeds maximum length'
        ],
    );

    foreach my $case (@invalid) {
        my ( $email, $description ) = @$case;

        ok(
            !$plugin->_valid_printer_email($email),
            "Rejects: $description"
        );
    }
};

$mock->unmock_all;

done_testing;
