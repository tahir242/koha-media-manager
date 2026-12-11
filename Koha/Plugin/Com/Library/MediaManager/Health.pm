package Koha::Plugin::Com::Library::MediaManager::Health;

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

use strict;
use warnings;
use Socket qw(AF_INET SOCK_STREAM getaddrinfo getnameinfo NI_NUMERICHOST);
use JSON::PP qw(decode_json);

# The connection test sends one unauthenticated GET to the MAM's discovery document. It only connects
# to an address the administrator approved (health_ips): the hostname is resolved here, every address
# must be approved, and the connection is pinned to that numeric address so a second lookup cannot send
# it elsewhere (DNS rebinding). The URL keeps the hostname, so TLS still sends it (SNI) and the
# certificate is verified against it. Koha's bundled Mojo::UserAgent does the HTTP and TLS.

sub check {
    my ($class, $config) = @_;
    my @allowed = split /,/, ($config->{health_ips} // '');
    return { reachable=>0, compatible=>0, message=>'Network tests disabled: no destination IPs approved.' } unless @allowed;
    my ($scheme,$host,$port,$base) = $config->{mam_url} =~ m{\A(https?)://([^/:]+)(?::([0-9]+))?(.*)\z};
    return { reachable=>0, compatible=>0, message=>'Application URL is not configured.' } unless $host;
    my $plain = $scheme eq 'http';
    return { reachable=>0, compatible=>0, message=>'Plain HTTP requires the test-only HTTP mode.' }
        if $plain && !$config->{insecure_http};
    $port ||= $plain ? 80 : 443;
    my %allowed = map { $_=>1 } @allowed;
    my ($error,@addresses) = getaddrinfo($host,$port,{ family=>AF_INET, socktype=>SOCK_STREAM });
    return { reachable=>0,compatible=>0,message=>'DNS lookup failed.' } if $error || !@addresses;
    for my $address (@addresses) {
        my ($err,$ip) = getnameinfo($address->{addr}, NI_NUMERICHOST);
        return {reachable=>0,compatible=>0,message=>'DNS destination is not approved.'} if $err || !$allowed{$ip};
    }
    my $result;
    eval {
        require Mojo::UserAgent;
        my $ua = Mojo::UserAgent->new(
            connect_timeout=>5, inactivity_timeout=>8, request_timeout=>8,
            max_redirects=>0, max_response_size=>16384,
        );
        # Mojo merges socket_options after its own address, so this pins the TCP connection.
        $ua->socket_options({ PeerAddrInfo=>[ $addresses[0] ] });
        my $authority = $host . ($port == ($plain ? 80 : 443) ? '' : ":$port");
        my $tx = $ua->get("$scheme://$authority$base/.well-known/koha-media-manager" => { Accept=>'application/json' });
        my $status = $tx->res->code;
        die 'No response' unless $status;
        # Belt and braces: the peer must be an approved address.
        die 'Unapproved peer' if defined $tx->remote_address && !$allowed{$tx->remote_address};
        my $json = eval { decode_json($tx->res->body // '') };
        my $compatible = $status == 200 && ref($json) eq 'HASH'
            && ($json->{protocol} // '') eq 'code-v2'
            && ($json->{audience} // '') eq 'media-manager';
        $result = {reachable=>1,compatible=>$compatible ? 1:0,
            message=>"HTTP $status; " . ($compatible ? 'protocol advertised.' : 'protocol not confirmed.') . ' Authenticated integration not verified.'
                . ($plain ? ' WARNING: unencrypted test-only HTTP.' : '')};
        1;
    } or do { $result = {reachable=>0,compatible=>0,message=>'Connection or TLS validation failed.'}; };
    return $result;
}
1;
