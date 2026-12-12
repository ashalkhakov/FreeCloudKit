# The server a container syncs with

A FreeCloudKit container is an OData service with ODataSync's part
(`ODataSyncService`): an ODataKit server over a Core Data store of the same
model the app has, made ready the same way. `fcl-serve` is that server, for
any app: it is given the app's compiled model and a folder to keep its
stores in.

```sh
fcl-serve -Model Notes.momd -StoreURL /var/lib/notes \
          -ServiceRoot https://cloud.example.org/notes/ -Port 8080 \
          -TrustedUserHeader X-Forwarded-User
```

and the app is told the same service root
(`[CKContainer containerWithIdentifier:…].serviceRoot`, or its defaults or
Info.plist: the README). It is built with the library (`make`, or
`make -f Makefile.apple`: `build/fcl-serve`), and installed with it on
GNUstep.

## Settings

From the property list `-Config` names, the environment (`FCL_PORT`,
`FCL_MODEL`, `FCL_STORE_URL`, …) and the command line, a later one winning.

| Setting | What |
|---|---|
| `Model` | the app's compiled model: a `.momd` (its current version is served; the others are what an older store may be of) or a `.mom` |
| `StoreURL` | a folder: each database's store is a SQLite file in it (`private.sqlite`, `public.sqlite`), made when first needed |
| `ServiceRoot` | the container's service root, as the apps are told it: the public URL the server is reached at. Default `http://127.0.0.1:<Port>/` |
| `Port`, `Localhost` | default 8080, on loopback only (`Localhost NO`: every address) |
| `TrustedUserHeader`, `ProxySecretHeader`, `ProxySecretEnvironment` | who is asking, from a header a proxy sets once it has signed them in |
| `JWTIssuer`, `JWTAudience`, `JWTKeysURL` | or from the access token a device sends, a JWT of this issuer |
| `IntrospectionEndpoint`, `IntrospectionClientID`, `IntrospectionSecretEnvironment` | or any access token, asked about at the provider |
| `RequiredScopes` | scopes every token needs |
| `AllowAnonymous` | `YES`: a request that names no one is answered too, once a sign-in is set |
| `AllowAnonymousMetadata` | `NO`: `$metadata` too is refused to one not signed in. Default `YES`: a device reads there how to sign in |
| `MaxPageSize`, `MaxPageBytes` | what one response holds, the rest a next link away |

Every other setting is HTTPServerKit's (ODataKit's `HSApplication.h`):
`HealthPath`, `ReadyPath`, `AccessLog`, `Metrics`, `AdminPort`,
`OTLPEndpoint`, `CORSOrigins`, and the rest. It listens for plain HTTP, and
is meant to sit behind a reverse proxy that has the certificate (ODataKit's
`Server/Examples` has nginx, Caddy and systemd files for its own
`ois-serve` to start from).

It serves until SIGINT or SIGTERM, logs to standard error, and exits 0 on a
clean stop, 1 on settings it cannot use. `GET /health` answers whether it
is up, `GET /ready` whether both stores answer.

## The model

The app's compiled model needs nothing of syncing in it. The server makes
it ready as a container makes its own
(`-[NSManagedObjectModel fcl_prepareForCloudKitInConfiguration:]`: each
entity its record name, the OData key, its version vector and its stamp;
[FCLModel.h](../Source/FreeCloudKit/include/FreeCloudKit/FCLModel.h)), and
adds ODataSync's server bookkeeping. The app and the server have to agree
on the model: `-initializeCloudKitSchemaWithOptions:error:` on the app's
container reads the service's `$metadata` and says what does not match.

## Where each database is

A container whose service root is `https://cloud.example.org/notes/` asks
for its private database at `https://cloud.example.org/notes/private/` and
its public one at `…/public/`, and `fcl-serve` serves both there, each an
OData service of its own over a store of its own. (A database that is
somewhere else is named by itself:
`-[FCLContainer setServiceRoot:forDatabaseScope:]`.)

## Who sees what

**The private database keeps each signed-in user's rows apart.** Whoever
asks is who the server's sign-in found (the principal's subject: the
proxy's header, or the token's `sub`). They see the rows that are theirs
and no others, however a row is reached: a set read, a row by its key,
through a relationship, in a delta. A row a write of theirs makes is
theirs. A row of someone else's is not there for them: asked for by its
key, it is a 404.

How: in the private database's model each entity has one attribute more,
`fclOwner`, the subject of whoever wrote the row
([FCLServerModel.h](../Server/FCLServerModel.h)). It is the server's
alone: the app's model has no such attribute, `$metadata` does not name it,
and no request can read, filter by or write it (`OData.served NO`). Each
set's handler (`FCLOwnedSetHandler`) adds "the caller's own" to every read
and stamps every insert, as SimpleNotes' server does. ODataKit's
permissions file could say the same (`where = "owner IN $user"`), but it
too needs the attribute and something to set it, so the handler alone is
the simpler of the two.

**The public database is one set of rows**, everyone's the server lets in:
whoever is signed in reads and writes all of it.

Who is let in is HTTPServerKit's. With a sign-in set, a request that names
no one is refused (401), in both databases. What follows from the
settings:

- **No sign-in set** (no `TrustedUserHeader`, `JWTIssuer` or
  `IntrospectionEndpoint`): no one is asked, every request is no one's,
  and everyone who reaches the server shares its private database too, as
  a household's own server on its own network. `fcl-serve` says so when it
  starts.
- **`AllowAnonymous YES` with a sign-in**: a request that names no one is
  answered too. In the private database it has the rows that are no one's.
- **A sign-in set later**: the rows written while there was none are no
  one's, and no signed-in user sees them. There is no setting yet that
  gives them to a user.

What is not kept apart, and what to know:

- The server remembers a deletion by the row's record name alone (ODataSync's
  tombstones), not by its owner. Record names are UUIDs a device makes, so
  two users do not meet there by chance.
- **A device whose account changes holds the rows of whoever is signed
  in.** Its container empties the mirrored store before it syncs as the
  next user (README, Signing in), so the first user's rows do not stay on
  the device beside the second's, and come again when the first signs in
  again. Each one's rows at the server are untouched by it
  (`Tests/FCLServerTests.m`). What the first user made on the device and
  had not sent is lost with the store.
- The service says what it wants of who signs in in its `$metadata`, and
  `FCLContainer` reads it there (`accountStatusWithCompletionHandler:`,
  `signInKind`). A proxy that signs users in is not something a device can
  be told of that way: the app, or the user's browser, signs in at the
  proxy, and the app tells its container who that is
  (`FCLContainer.accountName`). A device not told keeps what it had when
  the proxy's user changes: its container cannot say whose its rows are.
  The rows of the user before are then on it beside the next one's. They
  are not sent as the next user's, and each one's rows at the server stay
  theirs; one the next user changes is written at the server as a row of
  theirs.

## The stores, and a new version of the model

Each database's store is a SQLite file with persistent history (delta
links are read from it): do not delete its history, and back up the folder
as a whole (`*.sqlite`, `-wal`, `-shm`, and the hidden `_SUPPORT` folders
of large values).

When the app's model gains a version, start the server with the new
compiled model (the `.momd`, which has the older versions in it too). A
store made with an older version is brought to the current one before it
is opened: its model is looked for among the versions, each made ready the
same way, and the store carried over whole (`NSMigrationManager`, an
inferred mapping), its history and its rows' owners with it. The store
before is kept beside it as `private.sqlite.old` (and `public.sqlite.old`)
until the next time. A store of a model that is no version of the compiled
model stops the server from starting, with the store left as it was.

## A server of one's own

`fcl-serve` is `HSMain` with the application class `FCLServer`
([Server/FCLServer.h](../Server/FCLServer.h)). A server with routes,
stages or limits of its own subclasses it (`-configureDatabase:`, and
`HSApplication`'s `-configureRouter:`, `-configurePipeline:`) and calls
`HSMain` with its subclass.

A service in the process, with no socket, is what the library's own tests
sync with ([Tests/FCLTestSupport.m](../Tests/FCLTestSupport.m), `-setUp`):
the model made ready, a coordinator over a store with history, an
`ODataService` at the database's root, an `ODataSyncService` on it, and
the service given to the container as its `transport`.

## What the record API asks of a server

A container's databases (`CKDatabase`) ask the same service as a plain
OData client, with no version vector: the service counts what they write
as its own change, and devices take it at their next import. They use the
service's `$metadata` (the record types), JSON `$batch` with an atomicity
group (records saved together), ETags with `If-Match` and
`If-None-Match: *` (a save that must not overwrite another version),
PATCH to a key as an upsert, `Prefer: odata.maxpagesize` and next links (a
query's pages), and `$expand` of a to-one's key (references).
`fcl-serve` and any ODataKit service do all of it. Whose a record is, is
decided as for a device: by who asks (Who sees what, above).

## What is not there

- A permissions file for the public database (ODataKit's `Permissions`):
  everyone let in may change everything in it.
- Stores other than SQLite files (ODataKit's servers can keep theirs in
  PostgreSQL or MySQL through FreeCoreData's SQL stores).
- A way to give the rows no one owns to a user, or to move a user's rows
  to another subject.
- The shared database (`CKShare`), and ODataSync's peer tokens.
