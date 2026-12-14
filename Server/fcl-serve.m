// fcl-serve — the server a FreeCloudKit container syncs with.
// Copyright (C) 2026 FreeCloudKit contributors
// SPDX-License-Identifier: LGPL-2.1-or-later
//
//   fcl-serve -Model Notes.momd -StoreURL /var/lib/notes -ServiceRoot https://cloud.example.org/notes/ -Port 8080
//   fcl-serve -Config cloud.plist
//
// Given an app's compiled model, it serves the container's two databases
// over OData, with ODataSync's part on each:
//
//   <ServiceRoot>private/   each signed-in user's own rows
//   <ServiceRoot>public/    one set of rows, everyone's the server lets in
//
// The model is made ready as a container makes its own (each entity its
// record name, version vector and stamp), so the app's model needs nothing
// of syncing in it. Each database's store is a SQLite file with persistent
// history; one made with an older version of the model is brought to the
// current one when the server starts, and the one before kept beside it
// (.old).
//
// Settings come from the property list -Config names, the environment
// (FCL_PORT, FCL_MODEL, FCL_STORE_URL, ...), and the command line, a later
// one winning:
//
//   Model        the app's compiled model (.momd, .mom)
//   StoreURL     the folder the stores are kept in (private.sqlite,
//                public.sqlite), made when first needed
//   ServiceRoot  the container's service root, as the apps are told it: the
//                public URL the server is reached at (default
//                http://127.0.0.1:<Port>/)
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
// shares its private database too: a household's own server, on its own
// network. docs/server.md says more.
//
// It serves until SIGINT or SIGTERM, logs to standard error, and exits 0
// on a clean stop, 1 on settings it cannot use.

#import "FCLServer.h"

int main(int argc, const char *argv[])
{
  return HSMain(argc, argv, [FCLServer class]);
}
