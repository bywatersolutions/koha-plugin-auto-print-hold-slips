#!/usr/bin/perl

use Modern::Perl;
use utf8;

use Test::More;

use Koha::Database;
use Koha::Notice::Template;
use Koha::Notice::Templates;

use t::lib::TestBuilder;

use Koha::Plugin::Com::ByWaterSolutions::AutoPrintHoldSlips;

my $schema  = Koha::Database->new->schema;
my $guard   = $schema->txn_scope_guard;
my $builder = t::lib::TestBuilder->new;

my $class =
    'Koha::Plugin::Com::ByWaterSolutions::AutoPrintHoldSlips';

my $plugin = bless {}, $class;

my $key = {
    module                 => 'circulation',
    code                   => 'AUTO_PRINT_HOLD_SLIP',
    message_transport_type => 'print',
    lang                   => 'default',
};

my $global_key = {
    %$key,
    branchcode => '',
};

# Remove the existing default temporarily.
# The transaction rollback restores it.

Koha::Notice::Templates->search($global_key)->delete;

subtest 'Default notice installation' => sub {

    ok($plugin->install, 'Installation succeeds');

    my $notice =
        Koha::Notice::Templates->search($global_key)->next;

    ok($notice, 'Default notice created');

    is(
        $notice->name,
        'Automatic hold placement slip',
        'Correct notice name'
    );

    is($notice->is_html, 1, 'HTML notice enabled');

    like(
        $notice->content,
        qr/HOLD REQUEST/,
        'Default content installed'
    );

    is(
        Koha::Notice::Templates->search($global_key)->count,
        1,
        'Exactly one default notice exists'
    );
};

subtest 'Upgrade preserves customized notices' => sub {

    my $notice =
        Koha::Notice::Templates->search($global_key)->next;

    my $custom_content = '<p>Customized hold slip</p>';

    $notice->content($custom_content)->store;

    ok($plugin->upgrade, 'Upgrade succeeds');

    $notice->discard_changes;

    is(
        $notice->content,
        $custom_content,
        'Customized content preserved'
    );

    is(
        Koha::Notice::Templates->search($global_key)->count,
        1,
        'Upgrade does not create duplicate notices'
    );

    $notice->content(
        $plugin->_default_notice_content
    )->store;
};

my $pickup = $builder->build_object({
    class => 'Koha::Libraries',
    value => {
        branchname => 'Test Pickup Library',
    },
});

my $other_library = $builder->build_object({
    class => 'Koha::Libraries',
    value => {
        branchname => 'Test Holding Library',
    },
});

subtest 'Library-specific notice selection' => sub {

    my $custom = Koha::Notice::Template->new({
        %$key,
        branchcode => $pickup->branchcode,
        name       => 'Custom library hold slip',
        title      => 'Custom hold request',
        is_html    => 1,
        content    => '<p>LIBRARY SPECIFIC SLIP</p>',
    })->store;

    my $selected = $plugin->_get_hold_slip_template(
        $pickup->branchcode
    );

    is(
        $selected->id,
        $custom->id,
        'Library-specific notice takes precedence'
    );

    my $fallback = $plugin->_get_hold_slip_template(
        $other_library->branchcode
    );

    is(
        $fallback->branchcode,
        '',
        'Uncustomized library uses global notice'
    );

    $custom->delete;
};

my $patron = $builder->build_object({
    class => 'Koha::Patrons',
});

my $biblio = $builder->build_sample_biblio({
    title  => 'Café & Books <Special Edition>',
    author => 'Test Author',
});

my $item = $builder->build_sample_item({
    biblionumber => $biblio->biblionumber,
    holdingbranch => $other_library->branchcode,
    barcode      => 'AUTO-PRINT-TEST-001',
    itemcallnumber => 'TEST 123',
});

my $hold = $builder->build_object({
    class => 'Koha::Holds',
    value => {
        borrowernumber => $patron->borrowernumber,
        biblionumber   => $biblio->biblionumber,
        branchcode     => $pickup->branchcode,
        reservedate    => '2026-12-16',
        itemnumber     => undef,
        item_level_hold => 0,
    },
});

subtest 'Title-level hold rendering' => sub {

    my $html = $plugin->_render_hold_slip($hold);

    ok($html, 'HTML slip generated');

    like(
        $html,
        qr/<!DOCTYPE html>/i,
        'Complete HTML document generated'
    );

    like(
        $html,
        qr/charset="UTF-8"/i,
        'UTF-8 character encoding declared'
    );

    like(
        $html,
        qr/Test Pickup Library/,
        'Pickup library included'
    );

    like(
        $html,
        qr/Café &amp; Books &lt;Special Edition&gt;/,
        'Unicode and HTML escaping preserved'
    );

    like(
        $html,
        qr/Test Author/,
        'Author included'
    );

    like(
        $html,
        qr/Title-level hold/,
        'Correct hold type displayed'
    );

    unlike(
        $html,
        qr/<strong>Barcode:/,
        'Barcode omitted for title-level hold'
    );
};

subtest 'MARC punctuation removed before HTML escaping' => sub {

    my $original_title = $biblio->title;

    $biblio->title('Books & Reading /')->store;

    my $fresh_hold = $hold->get_from_storage;

    is(
        $fresh_hold->biblio->title,
        'Books & Reading /',
        'Updated bibliographic title available to hold'
    );

    my $html = $plugin->_render_hold_slip($fresh_hold);

    like(
        $html,
        qr{<strong>Books &amp; Reading\s*</strong>},
        'Trailing MARC punctuation removed'
    );

    unlike(
        $html,
        qr{Books &amp; Reading /},
        'Trailing slash omitted'
    );

    $biblio->title($original_title)->store;
};

subtest 'Item-level hold rendering' => sub {

    $hold->set({
        itemnumber      => $item->itemnumber,
        item_level_hold => 1,
    })->store;

    my $html = $plugin->_render_hold_slip($hold);

    like(
        $html,
        qr/Item-level hold/,
        'Correct hold type displayed'
    );

    like(
        $html,
        qr/AUTO-PRINT-TEST-001/,
        'Item barcode included'
    );

    like(
        $html,
        qr/TEST 123/,
        'Item call number included'
    );
};

subtest 'Title-level hold with assigned item' => sub {

    $hold->item_level_hold(0)->store;

    my $html = $plugin->_render_hold_slip($hold);

    like(
        $html,
        qr/Title-level hold/,
        'Assigned item does not change hold type'
    );

    unlike(
        $html,
        qr/AUTO-PRINT-TEST-001/,
        'Assigned item barcode omitted'
    );
};

subtest 'Customized notice rendering' => sub {

    Koha::Notice::Template->new({
        %$key,
        branchcode => $pickup->branchcode,
        name       => 'Custom library hold slip',
        title      => 'Custom hold request',
        is_html    => 1,
        content    => '<p>CUSTOM SLIP [% reserve.reserve_id %]</p>'
            . '<p>Pickup: [% branch.branchname | html %]</p>'
            . '<p>Holding: [% holding_library.branchname | html %]</p>',
    })->store;

    my $html = $plugin->_render_hold_slip($hold);

    like(
        $html,
        qr/CUSTOM SLIP @{[$hold->reserve_id]}/,
        'Custom notice rendered with hold information'
    );

    like(
        $html,
        qr/Pickup: Test Pickup Library/,
        'Pickup library remains available in custom notice'
    );

    like(
        $html,
        qr/Holding: Test Holding Library/,
        'Holding library available in custom notice'
    );
};

undef $guard;

done_testing;
