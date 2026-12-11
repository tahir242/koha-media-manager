use strict;
use warnings;
use Test::More;
use lib '.';
use Koha::Plugin::Com::Library::MediaManager::Health;
my $cfg={mam_url=>'https://dam.example.org',health_ips=>''};
my $r=Koha::Plugin::Com::Library::MediaManager::Health->check($cfg);
ok(!$r->{reachable},'no network request without approved destinations');
{
    no warnings qw(redefine once);
    local *Koha::Plugin::Com::Library::MediaManager::Health::getaddrinfo=sub { ('DNS failure') };
    $r=Koha::Plugin::Com::Library::MediaManager::Health->check({%$cfg,health_ips=>'10.0.0.5'});
    like($r->{message},qr/DNS lookup failed/,'DNS failure safely reported');
}
{
    no warnings qw(redefine once);
    local *Koha::Plugin::Com::Library::MediaManager::Health::getaddrinfo=sub { ('',{addr=>'fixture'}) };
    local *Koha::Plugin::Com::Library::MediaManager::Health::getnameinfo=sub { ('','169.254.169.254') };
    $r=Koha::Plugin::Com::Library::MediaManager::Health->check({%$cfg,health_ips=>'10.0.0.5'});
    like($r->{message},qr/not approved/,'DNS rebinding to metadata service blocked before connection');
}
# Stand-in for Koha's Mojo::UserAgent: records what the check asks for.
my (%ua_args,$ua_socket,$ua_url,$ua_response);
{
    package FakeRes;
    sub new { my ($c,%a)=@_; bless {%a},$c }
    sub code { $_[0]{code} }
    sub body { $_[0]{body} }
    package FakeTx;
    sub new { my ($c,%a)=@_; bless {%a},$c }
    sub res { FakeRes->new(%{$_[0]{res}}) }
    sub remote_address { $_[0]{peer} }
    package Mojo::UserAgent;
    $INC{'Mojo/UserAgent.pm'}=__FILE__;
    sub new { my ($c,%a)=@_; %ua_args=%a; bless {},$c }
    sub socket_options { $ua_socket=$_[1]; $_[0] }
    sub get { my ($self,$url)=@_; $ua_url=$url; ref $ua_response eq 'CODE' ? $ua_response->() : FakeTx->new(%$ua_response) }
}
{
    no warnings qw(redefine once);
    my $approved={addr=>'fixture-10.0.0.5'};
    local *Koha::Plugin::Com::Library::MediaManager::Health::getaddrinfo=sub { ('',$approved) };
    local *Koha::Plugin::Com::Library::MediaManager::Health::getnameinfo=sub { ('','10.0.0.5') };

    $ua_response={res=>{code=>200,body=>'{"protocol":"code-v2","audience":"media-manager"}'},peer=>'10.0.0.5'};
    $r=Koha::Plugin::Com::Library::MediaManager::Health->check({%$cfg,health_ips=>'10.0.0.5'});
    is_deeply($ua_socket,{PeerAddrInfo=>[$approved]},'connection pinned to the approved address');
    is($ua_url,'https://dam.example.org/.well-known/koha-media-manager','URL keeps the hostname for TLS SNI and certificate checks');
    is($ua_args{max_redirects},0,'redirects are not followed');
    ok($ua_args{max_response_size} && $ua_args{connect_timeout},'response size and time are limited');
    ok($r->{reachable} && $r->{compatible},'compatible MAM reported');

    $ua_response={res=>{code=>200,body=>'{}'},peer=>'169.254.169.254'};
    $r=Koha::Plugin::Com::Library::MediaManager::Health->check({%$cfg,health_ips=>'10.0.0.5'});
    ok(!$r->{reachable},'response from an unapproved peer rejected');

    $ua_response=sub { die 'sensitive transport error' };
    $r=Koha::Plugin::Com::Library::MediaManager::Health->check({%$cfg,health_ips=>'10.0.0.5'});
    ok(!$r->{reachable},'TLS failure rejected');
    unlike($r->{message},qr/sensitive/,'raw exceptions not exposed');

    $ua_response={res=>{code=>undef},peer=>undef};
    $r=Koha::Plugin::Com::Library::MediaManager::Health->check({%$cfg,health_ips=>'10.0.0.5'});
    ok(!$r->{reachable},'no response (connection or certificate error) reported as unreachable');
}
done_testing;
