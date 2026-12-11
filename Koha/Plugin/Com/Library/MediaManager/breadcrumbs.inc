[%# Koha staff breadcrumb trail (same markup as Koha's html_helpers "breadcrumbs" block). A fragment
    included by the plugin pages, which load i18n.inc for t().
    Parameters:
      mm_crumb  = current page label
      mm_parent = 1 to link the plugin dashboard before the current page
      mm_staff  = 1 for pages reached by cataloguers (no Administration links) %]
<div id="sub-header">
    <nav id="breadcrumbs" aria-label="Breadcrumb">
        <ol class="breadcrumb">
            <li class="breadcrumb-item">
                <a href="/cgi-bin/koha/mainpage.pl" title="[% t('Home') | html %]"><span class="visually-hidden-focusable">[% t('Home') %]</span></a>
            </li>
            [% IF mm_staff %]
            <li class="breadcrumb-item">
                <a href="/cgi-bin/koha/cataloguing/cataloging-home.pl">[% t('Cataloguing') %]</a>
            </li>
            [% ELSE %]
            <li class="breadcrumb-item">
                <a href="/cgi-bin/koha/admin/admin-home.pl">[% t('Administration') %]</a>
            </li>
            <li class="breadcrumb-item">
                <a href="/cgi-bin/koha/plugins/plugins-home.pl">[% t('Plugins') %]</a>
            </li>
            [% IF mm_parent %]
            <li class="breadcrumb-item">
                <a href="/cgi-bin/koha/plugins/run.pl?class=[% CLASS | uri %]&amp;method=tool">[% t('Media Asset Management (MAM)') %]</a>
            </li>
            [% END %]
            [% END %]
            <li class="breadcrumb-item active" aria-current="page">
                <a aria-disabled="true" tabindex="-1"><span>[% mm_crumb | html %]</span></a>
            </li>
        </ol>
    </nav>
</div>
