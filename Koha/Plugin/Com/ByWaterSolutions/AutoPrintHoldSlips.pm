package Koha::Plugin::Com::ByWaterSolutions::AutoPrintHoldSlips;

use Modern::Perl;

use base qw(Koha::Plugins::Base);

our $VERSION = '0.0.1';

our $metadata = {
    name            => 'Auto Print Hold Slips',
    author          => 'Laura Escamilla',
    date_authored   => '2026-12-16',
    date_updated    => '2026-12-16',
    minimum_version => '26.05.00.000',
    maximum_version => undef,
    version         => $VERSION,
    description     => 'Automatically generates and emails custom hold slips to configured library printers when holds are placed.',
};

sub new {
    my ( $class, $args ) = @_;

    $args ||= {};
    $args->{metadata} = $metadata;
    $args->{metadata}->{class} = $class;

    return $class->SUPER::new($args);
}

sub install {
    my ($self) = @_;

    return 1;
}

sub upgrade {
    my ($self) = @_;

    return 1;
}

sub uninstall {
    my ($self) = @_;

    return 1;
}

1;
