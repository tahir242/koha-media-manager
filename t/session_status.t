use strict;
use warnings;
use Test::More;
use lib '.', 't/lib';
use MockKoha;
use Digest::SHA qw(sha256_hex);
use Koha::Plugin::Com::Library::MediaManager;
use Koha::Plugin::Com::Library::MediaManager::Security qw(secret_hash seal_session unseal_session);

# Koha's session store, as the plugin sees it through Koha::Session.
our ($stored, @loaded);
BEGIN { $INC{'Koha/Session.pm'} = __FILE__; }
{
    package Koha::Session;
    sub get_session {
        my (undef,$args) = @_;
        my $s = bless {id=>undef,data=>{},modified=>1}, 'FixtureSession';
        if ($main::stored && $main::stored->{id} eq $args->{sessionID}) { %$s = (%$s,%$main::stored); }
        push @main::loaded,$s;
        return $s;
    }
    package FixtureSession;
    sub is_empty { !defined $_[0]->{id} }
    sub is_expired { 0 }
    sub id { $_[0]->{id} }
    sub param { $_[0]->{data}{$_[1]} }
    sub _unset_status { $_[0]->{modified} = 0 }
    package CGI::Session;
    sub STATUS_MODIFIED { 4 }
    package C4::Auth;
    sub _timeout_syspref { 600 }
    package GrantDB;
    our %grants;
    our @deleted;
    sub selectrow_array { 1000 }
    sub selectrow_hashref {
        my ($s,$sql,undef,$hash) = @_;
        return $grants{$hash} ? {%{$grants{$hash}},now_epoch=>1000} : undef;
    }
    sub do {
        my ($s,$sql,undef,@bind) = @_;
        if ($sql =~ /^DELETE/) { push @deleted,$bind[0]; delete $grants{$bind[0]}; }
        elsif ($sql =~ /^INSERT INTO mm_grants/) { $grants{$bind[0]} = {sealed_session=>$bind[1],patron_id=>$bind[2],expires_at=>1000+$bind[3]}; }
        return 1;
    }
    package SessionPlugin;
    our @ISA = ('Koha::Plugin::Com::Library::MediaManager');
    our $rate = 1;
    our @events;
    sub _db { bless {},'GrantDB' }
    sub _rate { $rate }
    sub _audit { push @events,[@_[1..$#_]]; }
}

# --- Sealing ---------------------------------------------------------------------------------
my $sid = 'a1b2c3d4e5f60718293a4b5c6d7e8f90';
my $ref = 'f' x 64;
my $sealed = seal_session($sid,$ref);
like($sealed,qr/\A[0-9a-f]{64}\z/,'sealed session is hex of the same length');
unlike($sealed,qr/\Q$sid\E/,'sealed value does not contain the session ID');
is(unseal_session($sealed,$ref),$sid,'the reference unseals the session ID');
isnt(unseal_session($sealed,'e' x 64) // '',$sid,'another reference does not');
ok(!defined seal_session('../../etc',$ref),'unexpected session ID characters are refused');
ok(!defined seal_session('x' x 33,$ref),'over-long session IDs are refused');
ok(!defined seal_session($sid,'short'),'malformed references are refused');

# --- Grant issue -----------------------------------------------------------------------------
my $p = SessionPlugin->new({});
$p->{data} = {mam_url=>'https://dam.example.org',instance_id=>'library',client_id=>'dam',
    code_ttl=>60,rotation_grace=>300,audit_retention=>90,button_label=>'Upload',
    staff_policy=>'cataloguers',health_ips=>'',protocol=>'code-v2',client_secret_hash=>secret_hash('a' x 64)};
my $reference = $p->_issue_session_grant($sid,7);
like($reference,qr/\A[0-9a-f]{64}\z/,'grant issued for a staff session');
my $grant = $GrantDB::grants{sha256_hex($reference)};
ok($grant,'grant stored under the hash of its reference');
isnt($grant->{sealed_session},$sid,'grant stores no plain session ID');
ok(!defined $p->_issue_session_grant(undef,7),'no grant without a session cookie');

# --- Status ----------------------------------------------------------------------------------
sub status { return $p->session_status({session_ref=>$_[0] // $reference},'dam','a' x 64,'192.0.2.9'); }
sub open_session { $main::stored = {id=>$sid,data=>{number=>7,interface=>'intranet',lasttime=>time(),@_}}; }

open_session();
my ($code,$body) = status();
is($code,200,'status answered');
ok($body->{active},'open Koha session is active');
is_deeply($body->{capabilities},[qw(media.access media.upload)],'current capabilities returned');
ok(!$loaded[-1]{modified},'the Koha session is never written back (access time discarded)');

{
    local $Koha::Patrons::patron->{flags} = 1;
    ($code,$body) = status();
    is_deeply($body->{capabilities},[qw(media.access media.upload media.manage media.admin)],'a permission change is reported');
}
{
    local $C4::Auth::permissions{edit_catalogue} = 0;
    ($code,$body) = status();
    ok(!$body->{active},'permission removal ends access');
    is($body->{reason},'access_revoked','reason: access revoked');
}
$reference = $p->_issue_session_grant($sid,7);
{
    local $Koha::Patrons::patron->{locked} = 1;
    ($code,$body) = status();
    is($body->{reason},'access_revoked','a locked account ends access');
}
$reference = $p->_issue_session_grant($sid,7);
open_session(lasttime=>time()-601);
($code,$body) = status();
ok(!$body->{active},'a Koha session past its timeout is not active');
is($body->{reason},'signed_out','reason: signed out');
ok(!$GrantDB::grants{sha256_hex($reference)},'an ended grant is deleted');

for my $case ([number=>8,'another patron'],[interface=>'opac','an OPAC session']) {
    $reference = $p->_issue_session_grant($sid,7);
    open_session($case->[0]=>$case->[1]);
    ($code,$body) = status();
    ok(!$body->{active},"$case->[2] does not keep a staff sign-in open");
}
$reference = $p->_issue_session_grant($sid,7);
$main::stored = undef; # Koha deleted the session at logout.
($code,$body) = status();
ok(!$body->{active},'Koha logout ends the MAM session');
is($body->{reason},'signed_out','reason after logout');

($code,$body) = status('0' x 64);
is_deeply([$code,$body->{active} ? 1 : 0,$body->{reason}],[200,0,'unknown'],'unknown reference');
$reference = $p->_issue_session_grant($sid,7);
$GrantDB::grants{sha256_hex($reference)}{expires_at} = 999;
open_session();
($code,$body) = status();
is($body->{reason},'unknown','expired grant');

($code) = $p->session_status({session_ref=>$reference},'dam','wrong','192.0.2.9');
is($code,401,'client credentials required');
($code) = $p->session_status({session_ref=>'XYZ'},'dam','a' x 64,'192.0.2.9');
is($code,400,'malformed reference');
($code) = $p->session_status({session_ref=>$reference,extra=>1},'dam','a' x 64,'192.0.2.9');
is($code,400,'unexpected fields refused');
{
    local $SessionPlugin::rate = 0;
    ($code) = status();
    is($code,429,'rate limited');
}

# --- Exchange carries the reference ----------------------------------------------------------
{
    package ExchangeStore;
    sub consume {
        my ($s,$code,$binding,$authorize,$audit) = @_;
        my $row = {patron_id=>7,biblio_id=>1,item_id=>undef,branch=>'MAIN',issuer=>'library',audience=>'media-manager',
            client_id=>'dam',issued_at=>990,expires_at=>1050,correlation_id=>'c' x 64,browser_state=>'s' x 43,
            session_grant=>$main::grant_ref};
        my $r = $authorize->($row);
        $audit->('success',$row);
        return ('success',$r);
    }
    package SessionPlugin;
    no warnings 'redefine';
    sub _store { bless {},'ExchangeStore' }
}
our $grant_ref = 'd' x 64;
($code,$body) = $p->exchange({code=>'c' x 64},'dam','a' x 64,'192.0.2.9');
is($body->{session_ref},'d' x 64,'exchange returns the session reference');
$grant_ref = undef;
($code,$body) = $p->exchange({code=>'c' x 64},'dam','a' x 64,'192.0.2.9');
ok(!exists $body->{session_ref},'no reference when none was issued');

done_testing;
