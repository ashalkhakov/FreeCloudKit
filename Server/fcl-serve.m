// fcl-serve — the server a FreeCloudKit container syncs with.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
//   fcl-serve -StoreURL /var/lib/freecloudkit -ServiceRoot https://cloud.example.org/ -Port 8080
//   fcl-serve -Config cloud.plist
//
// One server for any number of apps. Each has a container on it, by the
// identifier it has in the app's source, whose three databases are served
// over OData, with ODataSync's part on each:
//
//   <ServiceRoot>iCloud.org.example.Notes/private/   each signed-in user's
//                           own rows; public/, one set of rows, everyone's
//                           the server lets in; shared/, what others share
//   <ServiceRoot>admin/     the admin API, and at <ServiceRoot>console/ the
//                           admin app for a browser
//
// A container comes to be when its app's model is deployed to it: in the
// admin app, with fcltool (Tools/), or from the app. The model is made ready
// as a container makes its own (each entity its record name, version vector
// and stamp), so it needs nothing of syncing in it. Each database's store
// is a SQLite file with persistent history, or a schema in a database
// server; when a newer model is deployed it is brought to that.
//
// Settings come from the property list -Config names, the environment
// (FCL_PORT, FCL_STORE_URL, ...), and the command line, a later one
// winning:
//
//   StoreURL     the folder everything is kept in, made when first needed
//   Model        an app's compiled model (.momd, .mom), for a server of one
//                app: its databases are at <ServiceRoot>private/, public/
//                and shared/
//   Administrators  who manages the server: their sign-in's subjects
//   ContainerCreators  everyone: whoever signs in adds containers of their
//                own
//   ServiceRoot  the server's address, as the apps are told it: the public
//                URL it is reached at (default http://127.0.0.1:<Port>/)
//   Port         default 8080
//   Localhost    YES (the default): listen on loopback only, for a proxy
//                on the same machine
//   TrustedUserHeader   who is asking, from this header a proxy sets once
//                it has signed them in (X-Forwarded-User from
//                oauth2-proxy, Remote-User from Authelia); with
//                ProxySecretHeader and ProxySecretEnvironment, a secret
//                only the proxy knows
//   JWTIssuer, JWTAudience, JWTKeysURL   or from the access token a device
//                sends (Authorization: Bearer), a JWT of this issuer
//   IntrospectionEndpoint, IntrospectionClientID,
//   IntrospectionSecretEnvironment   or any access token, asked about
//   RequiredScopes  scopes every token needs
//   ClientID     the identity provider's client the apps sign in as, which
//                each app is told (default: JWTAudience)
//   AllowAnonymous  YES: a request that names no one is answered too; in
//                the private database it has the rows that are no one's
//   AllowAnonymousMetadata  NO: $metadata too is refused to one not signed
//                in (default YES: a device reads there how to sign in)
//   MaxPageSize, MaxPageBytes   what one response holds
//   HistoryRetention  seconds a store's history of changes is kept: a
//                device or a change token away for longer reads its
//                database again (default: all of it is kept)
//
// and every other setting of HTTPServerKit's (HSApplication.h): HealthPath,
// ReadyPath, AccessLog, Metrics, AdminPort, OTLPEndpoint, ...
//
// With no sign-in set, no one is asked, and everyone who reaches the server
// shares each container's private database too: a household's own server, on its own
// network. docs/server.md says more.
//
// It serves until SIGINT or SIGTERM, logs to standard error, and exits 0
// on a clean stop, 1 on settings it cannot use.

#import "FCLServer.h"

int main(int argc, const char *argv[])
{
  return HSMain(argc, argv, [FCLServer class]);
}
