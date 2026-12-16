package Koha::Plugin::Com::ByWaterSolutions::AutoPrintHoldSlips;

use Modern::Perl;

use JSON qw(encode_json decode_json);
use Email::Address;

use Koha::Libraries;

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


sub _valid_printer_email {
    my ( $self, $email ) = @_;

    return 0 unless defined $email && length $email;
    return 0 if $email =~ /[\r\n]/;

    my @addresses = Email::Address->parse($email);

    return 0 unless @addresses == 1;

    return $addresses[0]->address eq $email ? 1 : 0;
}

sub _get_config {
    my ($self) = @_;

    my $stored = $self->retrieve_data('configuration');

    return {
        enabled  => 0,
        printers => {},
    } unless $stored;

    return decode_json($stored);
}

sub configure {
    my ($self) = @_;

    my $cgi = $self->{cgi};
    my $config = $self->_get_config;

    my @libraries = Koha::Libraries->search(
        {},
        { order_by => 'branchname' }
    )->as_list;

    my @errors;
    my $saved = 0;

    if (
        $cgi->request_method eq 'POST'
        && ( $cgi->param('op') // '' ) eq 'cud-save'
    ) {
        my %printers;

        foreach my $library (@libraries) {
            my $branchcode = $library->branchcode;
            my $email = scalar $cgi->param("printer_$branchcode") // '';

            $email =~ s/^\s+|\s+$//g;

            next unless length $email;

            unless (
                $email !~ /[\r\n]/
                && $self->_valid_printer_email($email)
            ) {
                push @errors,
                    "Invalid printer email address for "
                    . $library->branchname;
            }

            $printers{$branchcode} = $email;
        }

        $config = {
            enabled  => $cgi->param('enabled') ? 1 : 0,
            printers => \%printers,
        };

        unless (@errors) {
            $self->store_data(
                { configuration => encode_json($config) }
            );

            $saved = 1;
        }
    }

    my @library_rows = map {
        {
            branchcode    => $_->branchcode,
            branchname    => $_->branchname,
            printer_email => $config->{printers}->{ $_->branchcode } // '',
        }
    } @libraries;

    my $template = $self->get_template(
        { file => 'configure.tt' }
    );

    $template->param(
        enabled   => $config->{enabled},
        libraries => \@library_rows,
        errors    => \@errors,
        saved     => $saved,
    );

    $self->output_html( $template->output );
}

1;
