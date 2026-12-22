package Koha::Plugin::Com::ByWaterSolutions::AutoPrintHoldSlips;

use Modern::Perl;

use JSON qw(encode_json decode_json);
use Email::Address;

use C4::Letters qw(EnqueueLetter GetPreparedLetter SendQueuedMessages);

use Koha::Libraries;
use Koha::Logger;
use Koha::Notice::Template;
use Koha::Notice::Templates;

use base qw(Koha::Plugins::Base);

our $VERSION = '1.1.0';

our $metadata = {
    name            => 'Auto Print Hold Slips',
    author          => 'Laura Escamilla',
    date_authored   => '2026-12-16',
    date_updated    => '2026-12-22',
    minimum_version => '26.05.00.000',
    maximum_version => undef,
    version         => $VERSION,
    description     => 'Automatically generates and emails custom item-level hold slips to holding library printers using immediate or queued delivery.',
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

    return $self->_install_default_notice;
}

sub upgrade {
    my ($self) = @_;

    return $self->_install_default_notice;
}

sub _install_default_notice {
    my ($self) = @_;

    my $notice_key = {
        module                 => 'circulation',
        code                   => 'AUTO_PRINT_HOLD_SLIP',
        branchcode             => '',
        message_transport_type => 'print',
        lang                   => 'default',
    };

    return 1 if Koha::Notice::Templates->search($notice_key)->count;

    Koha::Notice::Template->new(
        {
            %$notice_key,
            name    => 'Automatic hold placement slip',
            title   => 'Hold request',
            is_html => 1,
            content => $self->_default_notice_content,
        }
    )->store;

    return 1;
}

sub _default_notice_content {
    return <<'HTML';
[% USE KohaDates %]

<div style="font-family: Arial, sans-serif; font-size: 14px; padding: 8px;">

    <h2 style="text-align: center;">HOLD REQUEST</h2>

    <h3 style="text-align: center;">
        [% branch.branchname | html %]
    </h3>

    <hr />

    <p>
        <strong>Hold number:</strong>
        [% reserve.reserve_id | html %]
        <br />

        <strong>Date placed:</strong>
        [% reserve.reservedate | $KohaDates %]
        <br />

        <strong>Pickup library:</strong>
        [% branch.branchname | html %]
    </p>

    <hr />

    <h3>Requested title</h3>

    [% SET slip_title = biblio.title %]
    [% SET slip_author = biblio.author %]

    <p>
        <strong>[% slip_title | $Remove_MARC_punctuation | html %]</strong>
        <br />
        [% slip_author | $Remove_MARC_punctuation | html %]
    </p>

    [% IF reserve.item_level_hold %]
        <p>
            <strong>Hold type:</strong> Item-level hold
            <br />

            <strong>Barcode:</strong>
            [% item.barcode | html %]
            <br />

            <strong>Call number:</strong>
            [% item.itemcallnumber | html %]
        </p>
    [% ELSE %]
        <p>
            <strong>Hold type:</strong> Title-level hold
        </p>
    [% END %]

    <hr />

    <p style="text-align: center; font-size: 11px;">
        Automatically generated hold request
    </p>

</div>
HTML
}


sub _get_hold_slip_template {
    my ( $self, $branchcode ) = @_;

    my $key = {
        module                 => 'circulation',
        code                   => 'AUTO_PRINT_HOLD_SLIP',
        message_transport_type => 'print',
        lang                   => 'default',
    };

    my $template = Koha::Notice::Templates->search(
        {
            %$key,
            branchcode => $branchcode,
        }
    )->next;

    return $template if $template;

    return Koha::Notice::Templates->search(
        {
            %$key,
            branchcode => '',
        }
    )->next;
}

sub _render_hold_slip {
    my ( $self, $hold ) = @_;

    return unless $hold;

    my $template = $self->_get_hold_slip_template(
        $hold->branchcode
    );

    unless ($template) {
        warn "Auto Print Hold Slips: No notice template found";
        return;
    }

    my $objects = {
        reserve  => $hold,
        branch   => $hold->pickup_library,
        biblio   => $hold->biblio,
        borrower => $hold->patron,
    };

    if ( my $item = $hold->item ) {
        $objects->{item} = $item;
        $objects->{holding_library} =
            Koha::Libraries->find( $item->holdingbranch );
    }

    my $letter = GetPreparedLetter(
        letter                 => $template->unblessed,
        objects                => $objects,
        branchcode             => $hold->branchcode,
        message_transport_type => 'print',
        lang                   => 'default',
    );

    return unless $letter && defined $letter->{content};
    return unless $letter->{content} =~ /\S/;

    return $self->_wrap_hold_slip_html(
        $letter->{content}
    );
}

sub _wrap_hold_slip_html {
    my ( $self, $content ) = @_;

    return <<"HTML";
<!DOCTYPE html>
<html lang="en">
<head>
    <meta charset="UTF-8">
    <title>Hold request</title>
</head>
<body>
$content
</body>
</html>
HTML
}

sub after_hold_action {
    my ( $self, $params ) = @_;

    return unless ref($params) eq 'HASH';
    return unless ( $params->{action} // '' ) eq 'place';
    return unless ref( $params->{payload} ) eq 'HASH';

    my $hold = $params->{payload}->{hold};

    return unless $hold;

    my $message_id;

    my $success = eval {
        $message_id = $self->_process_hold($hold);
        1;
    };

    unless ($success) {
        Koha::Logger->get->error(
            "Auto Print Hold Slips: Failed to process hold "
                . $hold->reserve_id
        );

        return;
    }

    return $message_id;
}

sub _process_hold {
    my ( $self, $hold ) = @_;

    my $config = $self->_get_config;

    return unless $config->{enabled};

    # Only item-level holds have a specific item to retrieve.
    return unless $hold->item_level_hold;

    my $item = $hold->item;
    return unless $item;

    # Send the slip to the library currently holding the item.
    my $branchcode = $item->holdingbranch;
    return unless defined $branchcode && length $branchcode;

    my $printer_email =
        $config->{printers}->{$branchcode};

    return unless defined $printer_email
        && length $printer_email;

    unless ( $self->_valid_printer_email($printer_email) ) {
        Koha::Logger->get->warn(
            "Auto Print Hold Slips: Invalid printer email "
                . "configuration for library $branchcode"
        );

        return;
    }

    my $html = $self->_render_hold_slip($hold);

    unless ( defined $html && $html =~ /\S/ ) {
        Koha::Logger->get->warn(
            "Auto Print Hold Slips: Unable to render hold "
                . $hold->reserve_id
        );

        return;
    }

    my $message_id = $self->_queue_hold_slip(
        $hold,
        $printer_email,
        $html
    );

    return unless $message_id;

    if ( ( $config->{delivery_method} // 'queued' ) eq 'immediate' ) {
        $self->_send_hold_slip($message_id);
    }

    return $message_id;
}

sub _queue_hold_slip {
    my ( $self, $hold, $printer_email, $html ) = @_;

    my $reserve_id = $hold->reserve_id;

    my $item = $hold->item;
    return unless $item;

    my $branchcode = $item->holdingbranch;
    return unless defined $branchcode && length $branchcode;

    my $library = Koha::Libraries->find($branchcode);
    return unless $library;

    my $letter = {
        code    => 'AUTO_PRINT_HOLD_SLIP',
        title   => "Hold request $reserve_id",
        content => 'An automatically generated hold slip is attached.',
        is_html => 0,
    };

    my $attachment = {
        filename => "hold-slip-$reserve_id.html",
        type     => 'text/html',
        content  => $html,
    };

    my $message_id = EnqueueLetter(
        {
            letter                 => $letter,
            borrowernumber         => undef,
            message_transport_type => 'email',
            to_address             => $printer_email,
            from_address           => $library->from_email_address,
            attachments            => [$attachment],
        }
    );

    unless ($message_id) {
        Koha::Logger->get->warn(
            "Auto Print Hold Slips: Failed to queue slip "
                . "for hold $reserve_id"
        );

        return;
    }

    return $message_id;
}

sub _send_hold_slip {
    my ( $self, $message_id ) = @_;

    return unless $message_id;

    my $sent = eval {
        SendQueuedMessages( { message_id => $message_id } );
    };

    unless ($sent) {
        Koha::Logger->get->warn(
            "Auto Print Hold Slips: Immediate delivery unsuccessful "
                . "for message $message_id"
        );
    }

    return $sent;
}

sub uninstall {
    my ($self) = @_;

    return 1;
}


sub _valid_printer_email {
    my ( $self, $email ) = @_;

    return 0 unless defined $email && length $email;
    return 0 if length($email) > 254;
    return 0 if $email =~ /[\r\n]/;

    my @addresses = Email::Address->parse($email);

    return 0 unless @addresses == 1;

    return $addresses[0]->address eq $email ? 1 : 0;
}

sub _get_config {
    my ($self) = @_;

    my $stored = $self->retrieve_data('configuration');

    return {
        enabled         => 0,
        delivery_method => 'queued',
        printers        => {},
    } unless $stored;

    my $config = decode_json($stored);

    $config->{delivery_method} =
        ( $config->{delivery_method} // '' ) eq 'immediate'
        ? 'immediate'
        : 'queued';

    return $config;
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

        my $delivery_method =
            scalar $cgi->param('delivery_method') // 'queued';

        unless (
            $delivery_method eq 'queued'
            || $delivery_method eq 'immediate'
        ) {
            push @errors, 'Invalid email delivery method';
            $delivery_method = 'queued';
        }

        $config = {
            enabled         => $cgi->param('enabled') ? 1 : 0,
            delivery_method => $delivery_method,
            printers        => \%printers,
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
        enabled         => $config->{enabled},
        delivery_method => $config->{delivery_method},
        libraries => \@library_rows,
        errors    => \@errors,
        saved     => $saved,
    );

    $self->output_html( $template->output );
}

1;
