package Koha::Plugin::Com::Library::MediaManager;

# Copyright 2026 Tahir Ali Channa
#
# This file is part of Media Asset Management (MAM) for Koha.
#
# It is free software; you can redistribute it and/or modify it under the terms of the GNU General
# Public License as published by the Free Software Foundation; either version 3 of the License, or
# (at your option) any later version.
#
# It is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the
# implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public
# License for more details.
#
# You should have received a copy of the GNU General Public License along with it; if not, see
# <https://www.gnu.org/licenses>.

use Modern::Perl;
use base qw(Koha::Plugins::Base);
use C4::Context;
use C4::Auth qw(haspermission check_cookie_auth);
use CGI;
use Koha::Biblios;
use Koha::Items;
use Koha::Patrons;
use Koha::Token;
use JSON::PP qw(encode_json decode_json);
use Digest::SHA qw(sha256_hex);
use POSIX qw(strftime);
use URI::Escape qw(uri_escape);
use Koha::Plugin::Com::Library::MediaManager::Security qw(valid_id validate_config random_hex secret_hash secret_matches html_escape insecure_http_enabled
    seal_session unseal_session);
use Koha::Plugin::Com::Library::MediaManager::Store;
use Koha::Plugin::Com::Library::MediaManager::Health;

# Dotted versions: Koha compares them part by part, and the Koha plugin store reads minimum_version
# as a Koha release tag (v22.11.00), so it needs all three parts. maximum_version only makes Koha's plugin
# list warn on newer Koha (it compares the first two parts): raise it with each tested Koha release.
our $VERSION = '1.2.3';
our $metadata = {
    name=>'Media Asset Management (MAM)', author=>'Tahir Ali Channa',
    description=>'Adds "Attach Media" to bibliographic records and to each item\'s Actions menu. One click signs '
        .'staff in to the Media Asset Management (MAM) application (no second password), where they upload, review and '
        .'publish media files for that record or item.',
    date_authored=>'2026-10-21', date_updated=>'2026-12-11',
    minimum_version=>'22.11.00', maximum_version=>'26.11.00', version=>$VERSION,
    license=>'GPL-3.0-or-later',
};
my @settings = qw(mam_url instance_id client_id code_ttl rotation_grace button_label staff_policy reviewer_categories health_ips audit_retention);

sub new {
    my ($class,$args) = @_;
    $args ||= {};
    $args->{metadata} = { %$metadata, class=>$class };
    return $class->SUPER::new($args);
}

sub _table { return $_[0]->get_qualified_table_name($_[1]); }
sub _db { return C4::Context->dbh; }

sub install { return $_[0]->_migrate; }
sub upgrade { return $_[0]->_migrate; }

# Koha only calls a hook that is listed in plugin_methods, a table filled from the code loaded in the
# worker that handled the upload. A worker still running the previous version records its old
# methods, so a hook added by an upgrade (such as intranet_js) would never be called. Repair once per
# worker, from the record toolbar hook, which every version has registered.
my @registered_hooks = qw(intranet_js);
my $hooks_checked;
sub _register_hooks {
    my ($self) = @_;
    return 1 if $hooks_checked;
    my $ok = eval {
        require Koha::Plugins::Methods;
        require Koha::Plugins::Method;
        my $class = ref $self;
        for my $method (@registered_hooks) {
            next if Koha::Plugins::Methods->search({plugin_class=>$class,plugin_method=>$method})->count;
            Koha::Plugins::Method->new({plugin_class=>$class,plugin_method=>$method})->store;
        }
        1;
    };
    warn "MediaManager: could not register plugin hooks: $@" unless $ok;
    return $hooks_checked = $ok ? 1 : 0;
}

sub _migrate {
    my ($self) = @_;
    my $dbh = $self->_db;
    my $log = $self->_table('log');
    # Keep existing audit records intact. Structured details hold correlation IDs.
    $dbh->do(qq{CREATE TABLE IF NOT EXISTS $log (
        id INT AUTO_INCREMENT PRIMARY KEY, userid VARCHAR(75) NOT NULL,
        borrowernumber INT DEFAULT NULL, biblionumber INT DEFAULT NULL, itemnumber INT DEFAULT NULL,
        action VARCHAR(50) NOT NULL DEFAULT 'unknown', ip_address VARCHAR(45),
        status VARCHAR(20) NOT NULL DEFAULT 'success', details TEXT,
        created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
        INDEX idx_mm_created_at (created_at), INDEX idx_mm_userid (userid),
        INDEX idx_mm_biblionumber (biblionumber)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci}) or die 'Audit schema unavailable';
    my $codes = $self->_table('codes');
    $dbh->do(qq{CREATE TABLE IF NOT EXISTS $codes (
        code_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin PRIMARY KEY,
        patron_id INT NOT NULL, biblio_id INT NULL, item_id INT NULL, branch VARCHAR(10) NOT NULL,
        issuer VARCHAR(64) NOT NULL, audience VARCHAR(64) NOT NULL, client_id VARCHAR(64) NOT NULL,
        issued_at BIGINT NOT NULL, expires_at BIGINT NOT NULL, consumed_at BIGINT NULL,
        correlation_id CHAR(64) NOT NULL, browser_state VARCHAR(128) NOT NULL, INDEX mm_expiry (expires_at)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_bin}) or die 'Code schema unavailable';
    my $requests = $self->_table('requests');
    $dbh->do(qq{CREATE TABLE IF NOT EXISTS $requests (
        request_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin PRIMARY KEY,
        session_hash CHAR(64) NOT NULL, patron_id INT NOT NULL, biblio_id INT NULL, item_id INT NULL,
        branch VARCHAR(10) NOT NULL, binding CHAR(64) NOT NULL, expires_at BIGINT NOT NULL,
        consumed_at BIGINT NULL, correlation_id CHAR(64) NOT NULL, INDEX mm_request_expiry (expires_at)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_bin}) or die 'Initiation schema unavailable';
    my $rates = $self->_table('rates');
    $dbh->do(qq{CREATE TABLE IF NOT EXISTS $rates (
        bucket CHAR(64) CHARACTER SET ascii NOT NULL, window_id BIGINT NOT NULL,
        attempts INT NOT NULL, PRIMARY KEY (bucket,window_id), INDEX mm_window (window_id)
    ) ENGINE=InnoDB}) or die 'Rate schema unavailable';
    # Schema 3: optional item context. Tables created by earlier builds gain the columns.
    $self->_add_column($log,'itemnumber','INT DEFAULT NULL AFTER biblionumber');
    $self->_add_column($codes,'item_id','INT NULL AFTER biblio_id');
    $self->_add_column($requests,'item_id','INT NULL AFTER biblio_id');
    # Schema 4: dashboard sign-ins ("Go to MAM") carry no record.
    $self->_allow_null($_,'biblio_id') for $codes,$requests;
    # Schema 5: the MAM asks whether the Koha staff session behind a sign-in is still open.
    # A grant holds that session's ID sealed with a reference only the MAM keeps (Security.pm).
    my $grants = $self->_table('grants');
    $dbh->do(qq{CREATE TABLE IF NOT EXISTS $grants (
        grant_hash CHAR(64) CHARACTER SET ascii COLLATE ascii_bin PRIMARY KEY,
        sealed_session VARCHAR(64) CHARACTER SET ascii NOT NULL, patron_id INT NOT NULL,
        issued_at BIGINT NOT NULL, expires_at BIGINT NOT NULL, INDEX mm_grant_expiry (expires_at)
    ) ENGINE=InnoDB}) or die 'Session grant schema unavailable';
    $self->_add_column($codes,'session_grant','CHAR(64) CHARACTER SET ascii NULL AFTER browser_state');
    return $self->_defaults;
}

sub _add_column {
    my ($self,$table,$column,$ddl) = @_;
    my $dbh = $self->_db;
    my ($exists) = $dbh->selectrow_array(
        'SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME=? AND COLUMN_NAME=?',
        undef,$table,$column);
    return 1 if $exists;
    $dbh->do("ALTER TABLE $table ADD COLUMN $column $ddl") or die "Cannot add $table.$column";
    return 1;
}

sub _allow_null {
    my ($self,$table,$column) = @_;
    my $dbh = $self->_db;
    my ($nullable) = $dbh->selectrow_array(
        'SELECT IS_NULLABLE FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME=? AND COLUMN_NAME=?',
        undef,$table,$column);
    return 1 if !defined($nullable) || $nullable eq 'YES';
    $dbh->do("ALTER TABLE $table MODIFY COLUMN $column INT NULL") or die "Cannot change $table.$column";
    return 1;
}

sub _defaults {
    my ($self) = @_;
    my %defaults = (
        protocol=>'code-v2', code_ttl=>'60', rotation_grace=>'300',
        audit_retention=>'90', button_label=>'Attach Media',
        staff_policy=>'cataloguers', reviewer_categories=>'', health_ips=>'',
    );
    for my $key (keys %defaults) {
        $self->store_data({$key=>$defaults{$key}}) unless defined $self->retrieve_data($key);
    }
    $self->store_data({schema_version=>'5'}) unless ($self->retrieve_data('schema_version') // '') eq '5';
    # Rename the old default label of earlier builds; a label chosen by the administrator is kept.
    $self->store_data({button_label=>'Attach Media'})
        if ($self->retrieve_data('button_label') // '') eq 'Upload Secure Media';
    # Existing mam_url, shared_secret and allowed_permissions are preserved for rollback.
    # Legacy secrets are never promoted to v2 authentication credentials.
    return 1;
}

sub uninstall {
    my ($self) = @_;
    # Retain historical audits, invalidate pending grants and remove rate state.
    for my $name (qw(codes requests rates grants)) {
        my $table = $self->_table($name);
        $self->_db->do("DROP TABLE IF EXISTS $table") or die 'Uninstall failed';
    }
    return 1;
}

sub _config {
    my ($self) = @_;
    return { map { $_=>($self->retrieve_data($_) // '') } @settings };
}

sub _ready {
    my ($self) = @_;
    my (undef,$errors) = validate_config($self->_config,{allow_http=>$self->_insecure_http});
    return !@$errors && ($self->retrieve_data('protocol') // '') eq 'code-v2'
        && ($self->retrieve_data('client_secret_hash') // '') =~ /\A[0-9a-f]{64}\z/;
}

sub _patron {
    my ($self,$id) = @_;
    return unless valid_id($id);
    my $p = Koha::Patrons->find($id);
    return unless $p && $p->userid && !$p->account_locked && !$p->is_expired;
    return if $p->lost || $p->gonenoaddress || $p->is_debarred;
    return $p;
}

sub _capabilities {
    my ($self,$p) = @_;
    return [] unless $p && haspermission($p->userid,{catalogue=>1})
        && haspermission($p->userid,{plugins=>'tool'});
    return [qw(media.access media.upload media.manage media.admin)] if ($p->flags // 0) & 1;
    return [] unless ($self->retrieve_data('staff_policy') // '') eq 'cataloguers';
    return [] unless haspermission($p->userid,{editcatalogue=>'edit_catalogue'});
    # Cataloguers in a reviewer patron category may also review, approve and publish
    # (media.manage). The MAM role still decides whether they do; media.admin stays with
    # superlibrarians.
    my %reviewers = map { uc($_)=>1 } grep { length } split /,/, ($self->retrieve_data('reviewer_categories') // '');
    return [qw(media.access media.upload media.manage)] if $reviewers{uc($p->categorycode // '')};
    return [qw(media.access media.upload)];
}

sub _staff {
    my ($self,$cgi) = @_;
    my $cookie = $cgi->cookie('CGISESSID') // '';
    return unless $cookie;
    my ($status,$session) = check_cookie_auth($cookie,{catalogue=>1});
    return unless $status eq 'ok' && $session;
    # An OPAC session must not be promoted into a staff authorization.
    return unless ($session->param('interface') // '') eq 'intranet';
    my $p = $self->_patron($session->param('number'));
    return unless $p;
    my $env = C4::Context->userenv;
    return unless $env && ($env->{number} // '') eq $p->borrowernumber;
    return ($p,$session);
}

sub _admin {
    my ($self,$cgi) = @_;
    my ($p) = $self->_staff($cgi);
    return $p && (($p->flags // 0) & 1);
}

sub _csrf {
    my ($self,$cgi) = @_;
    my $session_id = scalar $cgi->cookie('CGISESSID');
    die 'Staff session required for CSRF token' unless defined($session_id) && length($session_id);
    my $token = Koha::Token->new->generate_csrf({session_id=>$session_id});
    die 'Could not generate staff CSRF token' unless defined($token) && length($token);
    return $token;
}

sub _form_params {
    my ($self,$cgi) = @_;
    # Koha.GenerateCSRF reads sessionID from the Template Toolkit stash.
    # The plugin-specific fallback supports older Koha without that TT method.
    return (
        sessionID => scalar $cgi->cookie('CGISESSID'),
        mm_csrf_token => $self->_csrf($cgi),
        # Shown on the pages so administrators can confirm which code Koha is running.
        mm_version => $VERSION,
    );
}
sub _valid_post {
    my ($self,$cgi) = @_;
    return $cgi->request_method eq 'POST' && Koha::Token->new->check_csrf({
        session_id=>scalar $cgi->cookie('CGISESSID'), token=>scalar $cgi->param('csrf_token'),
    });
}
sub _https { return ($ENV{HTTPS} // '') =~ /\A(?:on|1)\z/i; }
# TEST-ONLY HTTP mode: enabled by a superlibrarian with the button on the Configure page
# (plugin_data insecure_http=1), or by the server operator in koha-conf.xml.
sub _insecure_http {
    my ($self) = @_;
    return (insecure_http_enabled() || ($self->retrieve_data('insecure_http') // '') eq '1') ? 1 : 0;
}
# HTTPS, or the TEST-ONLY HTTP mode (see docs/CONFIGURATION.md).
sub _transport_ok { my ($self) = @_; return _https() || $self->_insecure_http; }

sub _audit {
    my ($self,$action,$status,$context,$details) = @_;
    $context ||= {};
    my $table = $self->_table('log');
    my $safe = { correlation_id=>$context->{correlation_id} // random_hex(), %{ $details || {} } };
    $self->_db->do(
        "INSERT INTO $table (userid,borrowernumber,biblionumber,itemnumber,action,ip_address,status,details) VALUES (?,?,?,?,?,?,?,?)",
        undef, $context->{userid} // '', $context->{patron_id}, $context->{biblio_id}, $context->{item_id},
        $action, substr($context->{source_ip} // $ENV{REMOTE_ADDR} // '',0,45), $status, encode_json($safe),
    ) or die 'Audit write failed';
}

sub _rate {
    my ($self,$key,$limit) = @_;
    my $t = $self->_table('rates');
    my $dbh = $self->_db;
    my ($window) = $dbh->selectrow_array('SELECT FLOOR(UNIX_TIMESTAMP()/60)');
    my $bucket = sha256_hex($key);
    $dbh->do("INSERT INTO $t (bucket,window_id,attempts) VALUES (?,?,1) ON DUPLICATE KEY UPDATE attempts=attempts+1",
        undef,$bucket,$window) or die 'Rate storage unavailable';
    my ($count) = $dbh->selectrow_array("SELECT attempts FROM $t WHERE bucket=? AND window_id=?",undef,$bucket,$window);
    return $count <= $limit;
}

sub configure {
    my ($self) = @_;
    my $cgi = $self->{cgi};
    return $self->_error('Access denied','Only superlibrarians may administer this integration.',403) unless $self->_admin($cgi);

    my $config = $self->_config;
    my $allow_http = $self->_insecure_http;
    my @errors;
    my $saved = 0;
    if ($cgi->request_method eq 'POST') {
        return $self->_error('Invalid request','CSRF validation failed.',403) unless $self->_valid_post($cgi);
        # "Allow HTTP (test networks only)" checkbox. Saving over plain HTTP requires it,
        # so running without HTTPS is always a conscious, audited choice.
        $allow_http = (scalar($cgi->param('insecure_http')) // '') eq '1' || insecure_http_enabled() ? 1 : 0;
        my %input = map { $_=>scalar($cgi->param($_)) // '' } @settings;
        my ($clean,$validation) = validate_config(\%input,{allow_http=>$allow_http});
        @errors = @$validation;
        push @errors,'Koha is opened over plain HTTP: tick "Allow HTTP" (test networks only) or use HTTPS.'
            unless _https() || $allow_http;
        my $secret = scalar($cgi->param('client_secret')) // '';
        push @errors,'Replacement secret must be 64 lowercase hexadecimal characters generated from 32 random bytes.'
            if length($secret) && $secret !~ /\A[0-9a-f]{64}\z/;
        push @errors,'A new client secret is required for first configuration.'
            unless length($secret) || $self->retrieve_data('client_secret_hash');
        if (!@errors) {
            # Look up the staff user before the transaction: check_cookie_auth creates a
            # CGI::Session whose DBI driver commits any open transaction when destroyed.
            my ($p) = $self->_staff($cgi);
            my $who = {userid=>$p->userid,patron_id=>$p->borrowernumber};
            my $dbh = $self->_db;
            eval {
                $dbh->begin_work or die 'Transaction unavailable';
                # Serialize administrator saves and rotations on a stable plugin_data row.
                $dbh->selectrow_array('SELECT plugin_value FROM plugin_data WHERE plugin_class=? AND plugin_key=? FOR UPDATE',
                    undef,ref($self),'schema_version');
                if (length($secret)) {
                    my ($now) = $dbh->selectrow_array('SELECT UNIX_TIMESTAMP()');
                    $self->store_data({
                        previous_secret_hash=>$self->retrieve_data('client_secret_hash') // '',
                        previous_secret_until=>$now+$clean->{rotation_grace},
                        client_secret_hash=>secret_hash($secret),
                    });
                }
                my $was_http = ($self->retrieve_data('insecure_http') // '') eq '1' ? 1 : 0;
                $self->store_data({%$clean, insecure_http=>$allow_http ? '1' : '0'});
                $self->_audit('configuration_updated','success',$who,{});
                $self->_audit($allow_http ? 'insecure_http_enabled' : 'insecure_http_disabled','success',$who,{})
                    if $was_http != $allow_http;
                $dbh->commit or die 'Commit failed';
                1;
            } or do {
                my $error = $@ || 'unknown error';
                eval { $dbh->rollback unless $dbh->{AutoCommit} };
                warn "MediaManager: configuration save failed: $error";
                push @errors,'Configuration could not be saved.';
            };
            $saved = !@errors;
        }
        $config = $clean;
    }
    my $template = $self->get_template({file=>'configure.tt'});
    $template->param(%$config, errors=>\@errors, saved=>$saved, $self->_form_params($cgi),
        insecure_http=>$allow_http, insecure_http_from_server=>insecure_http_enabled(), https=>_https() ? 1:0,
        secret_configured=>$self->retrieve_data('client_secret_hash') ? 1:0);
    $self->output_html($template->output,undef,{force_no_caching=>1});
}

sub intranet_catalog_biblio_enhancements_toolbar_button {
    my ($self) = @_;
    $self->_register_hooks;
    return '' unless $self->_ready && $self->_transport_ok;
    # Verified upstream: TT calls this hook without arguments or a CGI object.
    my $cgi = CGI->new;
    my ($p) = $self->_staff($cgi);
    return '' unless $p && @{$self->_capabilities($p)};
    my $id = scalar $cgi->param('biblionumber');
    return '' unless valid_id($id) && Koha::Biblios->find($id);
    my $csrf = html_escape($self->_csrf($cgi));
    my $label = html_escape($self->retrieve_data('button_label'));
    my $class = html_escape(ref $self);
    # The MAM opens in a new tab so staff keep their place in Koha while uploading.
    return qq{<div class="btn-group" id="media-manager-action"><form method="post" action="/cgi-bin/koha/plugins/run.pl" target="_blank" rel="noopener" style="display:inline">
<input type="hidden" name="class" value="$class"><input type="hidden" name="method" value="tool">
<input type="hidden" name="op" value="cud-authorize"><input type="hidden" name="csrf_token" value="$csrf">
<input type="hidden" name="biblionumber" value="$id">
<button class="btn btn-default" type="submit" title="Opens in a new tab"><i class="fa fa-paperclip" aria-hidden="true"></i> $label<span class="sr-only"> (opens in a new tab)</span></button></form></div>};
}

# Item-level "Attach Media". Koha has no item toolbar hook, so a small script adds an entry to each
# item's Actions menu on the record page (holdings table, drawn by DataTables and redrawn on paging)
# and on the add/edit item page. When the holdings table has no menu (Koha draws one only with local
# cover images enabled), the entry becomes a small button next to the item's Edit button.
# Koha 26.05 passes {page => script name}; older releases pass nothing, so the environment is checked too.
sub intranet_js {
    my ($self,$args) = @_;
    my $page = _item_page(ref($args) eq 'HASH' ? $args->{page} : undef);
    return '' unless $page && $self->_ready && $self->_transport_ok;
    my $cgi = CGI->new;
    my ($p) = $self->_staff($cgi);
    return '' unless $p && @{$self->_capabilities($p)};
    my $id = scalar $cgi->param('biblionumber');
    return '' unless valid_id($id) && Koha::Biblios->find($id);
    my $config = encode_json({
        class=>ref $self, csrf=>$self->_csrf($cgi), biblionumber=>0+$id,
        label=>$self->retrieve_data('button_label') // 'Attach Media',
    });
    # JSON inside <script>: data must never close the element or open a comment.
    $config =~ s/</\\u003c/g;
    $config =~ s/>/\\u003e/g;
    $config =~ s/&/\\u0026/g;
    return qq{<script>/* Media Manager $VERSION: item-level Attach Media */
(function(){
var c=$config;
if(!document.getElementById('cat_additem')&&!document.getElementById('catalog_detail'))return;
function itemOf(href){var m=/[?&]itemnumber=([1-9][0-9]{0,9})(?:[&#]|\$)/.exec(href||'');return m?m[1]:null;}
function open(itemnumber){
  var f=document.createElement('form');
  f.method='post';f.action='/cgi-bin/koha/plugins/run.pl';f.target='_blank';f.rel='noopener';f.style.display='none';
  var v={'class':c['class'],method:'tool',op:'cud-authorize',csrf_token:c.csrf,biblionumber:c.biblionumber,itemnumber:itemnumber};
  for(var k in v){var i=document.createElement('input');i.type='hidden';i.name=k;i.value=v[k];f.appendChild(i);}
  document.body.appendChild(f);f.submit();f.parentNode.removeChild(f);
}
function content(el,itemnumber){
  var icon=document.createElement('i');icon.className='fa fa-paperclip';icon.setAttribute('aria-hidden','true');el.appendChild(icon);
  el.appendChild(document.createTextNode(' '+c.label));
  var sr=document.createElement('span');sr.className='sr-only visually-hidden';sr.textContent=' (item '+itemnumber+', opens in a new tab)';el.appendChild(sr);
  el.title='Opens in a new tab';
  el.addEventListener('click',function(e){e.preventDefault();open(itemnumber);});
}
function enhance(){
  var links=document.querySelectorAll('a[href*="op=edititem"][href*="itemnumber="]');
  for(var i=0;i<links.length;i++){
    var n=itemOf(links[i].getAttribute('href'));
    var row=links[i].closest('tr');
    if(!n||!row||row.getAttribute('data-media-manager')===n)continue;
    var menu=row.querySelector('ul.dropdown-menu');
    row.setAttribute('data-media-manager',n);
    var a=document.createElement('a');a.href='#';a.setAttribute('role','button');
    content(a,n);
    if(menu){
      var li=document.createElement('li');li.className='media-manager-item-action';
      a.className='dropdown-item';li.appendChild(a);menu.appendChild(li);
    }else{
      // Without LocalCoverImages/OPACLocalCoverImages the record page shows a plain Edit button, no menu.
      a.className='btn btn-default btn-xs media-manager-item-action';
      links[i].after(' ',a);
    }
  }
}
enhance();
// Holdings tables are drawn (and redrawn on paging, sorting, filtering) after page load.
var queued=false;
new MutationObserver(function(){if(queued)return;queued=true;window.requestAnimationFrame(function(){queued=false;enhance();});})
  .observe(document.body,{childList:true,subtree:true});
})();
</script>};
}

# 'additem' or 'detail' when the request is one of the pages with item Actions menus.
sub _item_page {
    my ($page_hint) = @_;
    my $page = join ' ', grep { defined } $page_hint, @ENV{qw(SCRIPT_NAME REQUEST_URI PATH_INFO)};
    return 'additem' if $page =~ m{(?:\A|/)cataloguing/additem\.pl(?:\z|[?#\s])};
    return 'detail' if $page =~ m{(?:\A|/)catalogue/detail\.pl(?:\z|[?#\s])};
    return '';
}

sub tool {
    my ($self) = @_;
    my $cgi = $self->{cgi};
    my $op = scalar($cgi->param('op')) // '';
    my $ok = eval {
        if ($op eq 'cud-authorize') { $self->_authorize($cgi); }
        elsif ($op eq 'continue') { $self->_continue($cgi); }
        elsif ($op eq 'cud-complete') { $self->_complete($cgi); }
        elsif ($op eq 'redirect') { $self->_error('Protocol retired','Legacy HMAC handoff is disabled. Use the updated catalogue toolbar.',400); }
        else {
            # `return` inside eval leaves the eval, so return 1 after rendering an
            # error: otherwise a second "Service unavailable" page would be printed.
            unless ($self->_admin($cgi)) {
                $self->_error('Access denied','Only superlibrarians may view audit and diagnostics.',403);
                return 1;
            }
            my $health;
            if ($op eq 'cud-test') {
                unless ($self->_valid_post($cgi)) {
                    $self->_error('Invalid request','CSRF validation failed.',403);
                    return 1;
                }
                if ($self->_ready) {
                    $health = Koha::Plugin::Com::Library::MediaManager::Health->check({%{$self->_config},insecure_http=>$self->_insecure_http});
                } else { $health = {reachable=>0,compatible=>0,message=>'Complete configuration first.'}; }
                $self->_audit($health->{reachable} ? 'connection_test_success':'connection_test_failed',
                    $health->{reachable} ? 'success':'failed',{userid=>C4::Context->userenv->{userid},patron_id=>C4::Context->userenv->{number}},{});
            }
            $self->_dashboard($cgi,$health);
        }
        1;
    };
    return $self->_error('Service unavailable','The integration could not complete the request. Contact the Koha administrator.',503) unless $ok;
}

sub _authorize {
    my ($self,$cgi) = @_;
    return $self->_error('HTTPS required','Use the HTTPS staff interface.',400) unless $self->_transport_ok;
    return $self->_error('Invalid request','A valid staff POST with CSRF protection is required.',403) unless $self->_valid_post($cgi);
    my ($p,$session) = $self->_staff($cgi);
    return $self->_error('Authentication required','Sign into the staff interface.',401) unless $p;
    my $ctx = {userid=>$p->userid,patron_id=>$p->borrowernumber,correlation_id=>random_hex()};
    $self->_audit('sso_authorization_started','started',$ctx,{});
    return $self->_error('Not configured','The administrator must configure protocol v2.',503) unless $self->_ready;
    unless (@{$self->_capabilities($p)}) {
        $self->_audit('permission_denied','denied',$ctx,{});
        return $self->_error('Access denied','Required staff permissions are missing.',403);
    }
    return $self->_error('Too many requests','Try again in one minute.',429) unless $self->_rate('staff:'.$p->borrowernumber,20);
    # "Go to MAM" on the dashboard signs in without a record; the MAM then opens on its own dashboard.
    my ($id,$item_id);
    unless ((scalar($cgi->param('scope')) // '') eq 'dashboard') {
        $id = scalar $cgi->param('biblionumber');
        return $self->_error('Invalid record','Choose an existing bibliographic record.',400) unless valid_id($id);
        return $self->_error('Record unavailable','This bibliographic record is unavailable.',404) unless Koha::Biblios->find($id);
        $ctx->{biblio_id} = 0+$id;
        $item_id = scalar $cgi->param('itemnumber');
        if (defined($item_id) && length($item_id)) {
            return $self->_error('Invalid item','Choose an existing item.',400) unless valid_id($item_id);
            return $self->_error('Item unavailable','This item is unavailable or belongs to another record.',404)
                unless _item_of($item_id,$id);
            $ctx->{item_id} = 0+$item_id;
        } else { $item_id = undef; }
    }
    my $cfg = $self->_config;
    my $request = random_hex();
    my $dbh = $self->_db;
    my $table = $self->_table('requests');
    $dbh->do("INSERT INTO $table (request_hash,session_hash,patron_id,biblio_id,item_id,branch,binding,expires_at,correlation_id) VALUES (?,?,?,?,?,?,?,UNIX_TIMESTAMP()+120,?)",
        undef,sha256_hex($request),sha256_hex(scalar $cgi->cookie('CGISESSID')),
        $p->borrowernumber,$id,$item_id,C4::Context->userenv->{branch} // '',_binding($cfg),$ctx->{correlation_id})
        or die 'Cannot store initiation';
    print $cgi->redirect(-uri=>$cfg->{mam_url}.'/sso/koha/start?request='.$request,
        -status=>'303 See Other', -Cache_Control=>'no-store', -Pragma=>'no-cache', -Referrer_Policy=>'no-referrer');
    return;
}

# The item exists and still belongs to the record (items can be moved between records).
sub _item_of {
    my ($item_id,$biblio_id) = @_;
    return unless valid_id($item_id);
    my $item = Koha::Items->find($item_id);
    return unless $item && $item->biblionumber == $biblio_id;
    return $item;
}

# The record (and item) of a sign-in still exist; a dashboard sign-in has neither.
sub _context_ok {
    my ($row) = @_;
    return !defined($row->{item_id}) unless defined $row->{biblio_id};
    return Koha::Biblios->find($row->{biblio_id})
        && (!defined($row->{item_id}) || _item_of($row->{item_id},$row->{biblio_id}));
}

sub _binding {
    my ($cfg) = @_;
    return sha256_hex(join "\0",@$cfg{qw(mam_url instance_id client_id)});
}

sub _continue {
    my ($self,$cgi) = @_;
    my ($p) = $self->_staff($cgi);
    return $self->_error('Access denied','A valid HTTPS staff session is required.',403)
        unless $p && $self->_transport_ok;
    my $request = scalar($cgi->param('request')) // '';
    my $state = scalar($cgi->param('state')) // '';
    return $self->_error('Invalid request','Invalid browser binding.',400)
        unless $request =~ /\A[0-9a-f]{64}\z/ && $state =~ /\A[A-Za-z0-9_-]{43,128}\z/;
    # Cross-site top-level GET carries SameSite=Lax staff cookies. The local POST
    # then uses Koha CSRF protection; no grant is created by this GET.
    my $template = $self->get_template({file=>'continue.tt'});
    $template->param(request=>$request,state=>$state,$self->_form_params($cgi));
    $self->output_html($template->output,undef,{force_no_caching=>1});
}

sub _complete {
    my ($self,$cgi) = @_;
    return $self->_error('Invalid request','A valid HTTPS POST is required.',403)
        unless $self->_transport_ok && $self->_valid_post($cgi);
    my ($p) = $self->_staff($cgi);
    return $self->_error('Access denied','Staff authorization is unavailable.',403)
        unless $p && $self->_ready && @{$self->_capabilities($p)};
    my $request = scalar($cgi->param('request')) // '';
    my $state = scalar($cgi->param('state')) // '';
    return $self->_error('Invalid request','Invalid browser binding.',400)
        unless $request =~ /\A[0-9a-f]{64}\z/ && $state =~ /\A[A-Za-z0-9_-]{43,128}\z/;
    my $cfg = $self->_config;
    my $dbh = $self->_db;
    my $table = $self->_table('requests');
    my $code = random_hex();
    my $ok = eval {
        $dbh->begin_work or die 'Cannot begin';
        my $row = $dbh->selectrow_hashref("SELECT *,UNIX_TIMESTAMP() AS now_epoch FROM $table WHERE request_hash=? FOR UPDATE",
            undef,sha256_hex($request));
        die 'Invalid initiation' unless $row && !defined($row->{consumed_at})
            && $row->{expires_at} > $row->{now_epoch}
            && $row->{session_hash} eq sha256_hex(scalar $cgi->cookie('CGISESSID'))
            && $row->{patron_id} == $p->borrowernumber && $row->{binding} eq _binding($cfg)
            && _context_ok($row);
        $dbh->do("UPDATE $table SET consumed_at=UNIX_TIMESTAMP() WHERE request_hash=?",undef,sha256_hex($request))
            or die 'Cannot consume initiation';
        # Lets the MAM end its session when this Koha session ends (session_status).
        my $session_grant = $self->_issue_session_grant(scalar $cgi->cookie('CGISESSID'),$p->borrowernumber);
        $self->_store->issue($code,{
            patron_id=>$p->borrowernumber,biblio_id=>$row->{biblio_id},item_id=>$row->{item_id},branch=>$row->{branch},
            issuer=>$cfg->{instance_id},audience=>'media-manager',client_id=>$cfg->{client_id},
            ttl=>$cfg->{code_ttl},correlation_id=>$row->{correlation_id},browser_state=>$state,
            session_grant=>$session_grant,
        });
        $self->_audit('sso_authorization_issued','success',{
            userid=>$p->userid,patron_id=>$p->borrowernumber,biblio_id=>$row->{biblio_id},item_id=>$row->{item_id},
            correlation_id=>$row->{correlation_id},
        },{transport=>_https() ? 'https' : 'insecure_http_test'});
        $dbh->commit or die 'Cannot commit';
        1;
    };
    unless ($ok) {
        eval { $dbh->rollback unless $dbh->{AutoCommit} };
        $self->_audit('sso_exchange_failed','failed',{userid=>$p->userid,patron_id=>$p->borrowernumber},{reason=>'browser_binding_failed'});
        return $self->_error('Handoff unavailable','The initiation expired, was already used, or belongs to another staff session. Start again from the catalogue.',400);
    }
    print $cgi->redirect(-uri=>$cfg->{mam_url}.'/sso/koha?code='.$code.'&state='.$state,
        -status=>'303 See Other', -Cache_Control=>'no-store', -Pragma=>'no-cache', -Referrer_Policy=>'no-referrer');
    return;
}

sub _store {
    my ($self) = @_;
    return Koha::Plugin::Com::Library::MediaManager::Store->new($self->_db,$self->_table('codes'));
}

use constant SESSION_GRANT_LIFETIME => 86400;

# Returns the reference the MAM will hold, or undef when the session cannot be tracked
# (the MAM then falls back to its own session lifetime, as with plugins before 1.2).
sub _issue_session_grant {
    my ($self,$session_id,$patron_id) = @_;
    my $reference = random_hex();
    my $sealed = seal_session($session_id,$reference);
    return unless defined $sealed;
    my $t = $self->_table('grants');
    $self->_db->do("INSERT INTO $t (grant_hash,sealed_session,patron_id,issued_at,expires_at) VALUES (?,?,?,UNIX_TIMESTAMP(),UNIX_TIMESTAMP()+?)",
        undef,sha256_hex($reference),$sealed,$patron_id,SESSION_GRANT_LIFETIME) or die 'Session grant storage unavailable';
    return $reference;
}

sub _client_authenticated {
    my ($self,$client,$secret) = @_;
    my ($now) = $self->_db->selectrow_array('SELECT UNIX_TIMESTAMP()');
    return defined($client) && $client eq $self->retrieve_data('client_id')
        && (secret_matches($secret,$self->retrieve_data('client_secret_hash'))
        || (($self->retrieve_data('previous_secret_until') // 0) > $now
            && secret_matches($secret,$self->retrieve_data('previous_secret_hash'))));
}

# Whether the Koha staff session behind a MAM sign-in is still open, and what that person may
# do now. Read-only: it never extends the Koha session.
sub session_status {
    my ($self,$body,$client,$secret,$ip) = @_;
    return (503,{error=>'temporarily_unavailable'}) unless $self->is_enabled && $self->_ready;
    unless ($self->_rate('session:global',3000) && $self->_rate('session:'.$ip,600)) {
        return (429,{error=>'rate_limited'});
    }
    unless ($self->_client_authenticated($client,$secret)) {
        $self->_audit('session_check_failed','failed',{source_ip=>$ip},{reason=>'invalid_client'});
        return (401,{error=>'invalid_client'});
    }
    unless (ref($body) eq 'HASH' && keys(%$body) == 1 && defined($body->{session_ref})
        && !ref($body->{session_ref}) && $body->{session_ref} =~ /\A[0-9a-f]{64}\z/) {
        return (400,{error=>'invalid_request'});
    }
    my $reference = $body->{session_ref};
    my $t = $self->_table('grants');
    my $grant = $self->_db->selectrow_hashref("SELECT *,UNIX_TIMESTAMP() AS now_epoch FROM $t WHERE grant_hash=?",
        undef,sha256_hex($reference));
    my $inactive = sub {
        my ($reason) = @_;
        $self->_db->do("DELETE FROM $t WHERE grant_hash=?",undef,sha256_hex($reference)) if $grant;
        return (200,{active=>JSON::PP::false,reason=>$reason});
    };
    return $inactive->('unknown') unless $grant && $grant->{expires_at} > $grant->{now_epoch};
    my $session_id = unseal_session($grant->{sealed_session},$reference);
    return $inactive->('unknown') unless defined $session_id;
    return $inactive->('signed_out') unless $self->_koha_session_open($session_id,$grant->{patron_id});
    my $p = $self->_patron($grant->{patron_id});
    my $caps = $p ? $self->_capabilities($p) : [];
    return $inactive->('access_revoked') unless @$caps;
    return (200,{active=>JSON::PP::true,capabilities=>$caps});
}

sub _koha_session_open {
    my ($self,$session_id,$patron_id) = @_;
    require Koha::Session;
    my $session = Koha::Session->get_session({sessionID=>$session_id});
    return 0 unless $session && !$session->is_empty && !$session->is_expired && ($session->id // '') eq $session_id;
    my $timeout = C4::Auth->can('_timeout_syspref') ? C4::Auth::_timeout_syspref()
        : (C4::Context->preference('timeout') || 600);
    my $last = $session->param('lasttime');
    my $open = ($session->param('number') // '') eq $patron_id
        && ($session->param('interface') // '') eq 'intranet'
        && defined($last) && $last =~ /\A[0-9]+\z/ && $last >= time() - $timeout;
    # CGI::Session->load marks the session modified (access time) and writes it back when the object
    # goes away; that write could undo a concurrent Koha request, so discard it.
    $session->_unset_status(CGI::Session::STATUS_MODIFIED()) if $session->can('_unset_status');
    return $open ? 1 : 0;
}

sub exchange {
    my ($self,$body,$client,$secret,$ip) = @_;
    my $ctx = {source_ip=>$ip,correlation_id=>random_hex()};
    return (503,{error=>'temporarily_unavailable'}) unless $self->is_enabled && $self->_ready;
    unless ($self->_rate('exchange:global',600) && $self->_rate('exchange:'.$ip,60)) {
        return (429,{error=>'rate_limited'});
    }
    my $authenticated = $self->_client_authenticated($client,$secret);
    unless ($authenticated) {
        $self->_audit('sso_exchange_failed','failed',$ctx,{reason=>'invalid_client'});
        return (401,{error=>'invalid_client'});
    }
    unless (ref($body) eq 'HASH' && keys(%$body) == 1 && defined($body->{code})
        && !ref($body->{code}) && $body->{code} =~ /\A[0-9a-f]{64}\z/) {
        $self->_audit('sso_exchange_failed','failed',$ctx,{reason=>'invalid_request'});
        return (400,{error=>'invalid_request'});
    }
    my $cfg = $self->_config;
    my ($status,$response) = $self->_store->consume($body->{code},
        {issuer=>$cfg->{instance_id},audience=>'media-manager',client_id=>$client},
        sub {
            my ($row) = @_;
            my $p = $self->_patron($row->{patron_id});
            return unless $p && _context_ok($row);
            $ctx->{userid} = $p->userid;
            my $caps = $self->_capabilities($p);
            return unless @$caps;
            return {
                success=>JSON::PP::true, protocol=>'code-v2', iss=>$row->{issuer}, aud=>$row->{audience},
                identity=>{provider=>'koha',instance=>$row->{issuer},patron_id=>0+$p->borrowernumber,userid=>$p->userid},
                context=>{biblio_id=>defined($row->{biblio_id}) ? 0+$row->{biblio_id} : undef,branch=>$row->{branch},
                    item_id=>defined($row->{item_id}) ? 0+$row->{item_id} : undef},
                capabilities=>$caps,issued_at=>0+$row->{issued_at},expires_at=>0+$row->{expires_at},
                correlation_id=>$row->{correlation_id},state=>$row->{browser_state},
                (defined($row->{session_grant}) ? (session_ref=>$row->{session_grant}) : ()),
            };
        },
        sub {
            my ($result,$row) = @_;
            my %event = (success=>'sso_exchange_success',replay=>'sso_replay_rejected',
                expired=>'sso_code_expired',permission_denied=>'permission_denied');
            my $event_ctx = {%$ctx};
            if ($row) { @$event_ctx{qw(patron_id biblio_id item_id correlation_id)} = @$row{qw(patron_id biblio_id item_id correlation_id)}; }
            $self->_audit($event{$result} // 'sso_exchange_failed',$result eq 'success' ? 'success':'failed',$event_ctx,{});
        });
    return (200,$response) if $status eq 'success';
    return (403,{error=>'access_denied'}) if $status eq 'permission_denied';
    return (400,{error=>'invalid_grant'});
}

sub api_namespace { return 'media-manager'; }
sub api_routes {
    my ($self) = @_;
    open my $fh,'<:raw',$self->mbf_path('openapi.json') or die 'Missing route schema';
    local $/;
    return decode_json(<$fh>);
}

sub _dashboard {
    my ($self,$cgi,$health) = @_;
    my $per_page = 20;
    my $page = scalar($cgi->param('page')) // 1;
    $page = 1 unless $page =~ /\A[1-9][0-9]{0,4}\z/;
    my $action = scalar($cgi->param('event')) // '';
    $action = '' unless $action =~ /\A[a-z_]{1,50}\z/;
    my $t = $self->_table('log');
    my $where = $action ? ' WHERE action=?' : '';
    my @bind = $action ? ($action) : ();
    my ($total) = $self->_db->selectrow_array("SELECT COUNT(*) FROM $t$where",undef,@bind);
    $total ||= 0;
    my $pages = $total ? int(($total + $per_page - 1) / $per_page) : 1;
    $page = $pages if $page > $pages;
    my $logs = $self->_db->selectall_arrayref(
        "SELECT *, UNIX_TIMESTAMP(created_at) AS event_epoch FROM $t$where ORDER BY id DESC LIMIT ? OFFSET ?",
        {Slice=>{}},@bind,$per_page,($page-1)*$per_page) || [];
    $_->{utc_time} = strftime('%Y-%m-%d %H:%M:%S UTC',gmtime($_->{event_epoch})) for @$logs;
    # Page numbers shown around the current page (first and last are always offered as links).
    my $from = $page - 2 < 1 ? 1 : $page - 2;
    my $to = $from + 4 > $pages ? $pages : $from + 4;
    $from = $to - 4 < 1 ? 1 : $to - 4;
    my $storage = eval {
        for my $name (qw(log requests codes rates)) {
            $self->_db->selectrow_array('SELECT COUNT(*) FROM '.$self->_table($name).' WHERE 1=0');
        }
        1;
    };
    my $template = $self->get_template({file=>'tool.tt'});
    $template->param(%{$self->_config},is_configured=>$self->_ready,storage_ok=>$storage ? 1:0,
        logs=>$logs,page=>$page,pages=>$pages,total=>$total,page_numbers=>[$from..$to],
        first_row=>$total ? ($page-1)*$per_page+1 : 0, last_row=>($page-1)*$per_page+scalar(@$logs),
        previous=>$page-1,next=>$page < $pages ? $page+1 : 0,event=>$action,
        page_base=>'/cgi-bin/koha/plugins/run.pl?class='.uri_escape(__PACKAGE__).'&method=tool&event='.uri_escape($action).'&page=',
        insecure_http=>$self->_insecure_http,
        health=>$health,$self->_form_params($cgi));
    $self->output_html($template->output,undef,{force_no_caching=>1});
}

sub _error {
    my ($self,$title,$message,$status) = @_;
    my $template = $self->get_template({file=>'error.tt'});
    $template->param(error_title=>$title,error_message=>$message);
    $self->output_html($template->output,($status // 400).' Error',{force_no_caching=>1});
    return;
}

sub maintenance {
    my ($self) = @_;
    my $days = $self->retrieve_data('audit_retention') // 90;
    die 'Invalid retention' unless $days =~ /\A[0-9]{1,4}\z/ && $days >= 1 && $days <= 3650;
    my $dbh = $self->_db;
    # Bounded batches, run only by the explicitly installed maintenance command.
    for my $spec (
        ['log','created_at < DATE_SUB(NOW(), INTERVAL ? DAY)',$days],
        ['codes','expires_at < UNIX_TIMESTAMP()-?',86400],
        ['requests','expires_at < UNIX_TIMESTAMP()-?',86400],
        ['rates','window_id < FLOOR(UNIX_TIMESTAMP()/60)-?',60],
        ['grants','expires_at < UNIX_TIMESTAMP()-?',0],
    ) {
        my ($name,$predicate,$value) = @$spec;
        my $t = $self->_table($name);
        for (1..100) {
            my $rows = $dbh->do("DELETE FROM $t WHERE $predicate LIMIT 1000",undef,$value);
            die 'Maintenance failed' unless defined $rows;
            last if $rows < 1000;
        }
    }
    return 1;
}
1;
