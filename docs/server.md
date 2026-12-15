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
Info.plist: [container.md](container.md#tell-the-app-where-the-server-is)). It is built with the library (`make`, or
`make -f Makefile.apple`: `build/fcl-serve`), and installed with it on
GNUstep.

## Settings

From the property list `-Config` names, the environment (`FCL_PORT`,
`FCL_MODEL`, `FCL_STORE_URL`, …) and the command line, a later one winning.

| Setting | What |
|---|---|
| `Model` | the app's compiled model: a `.momd` (its current version is served; the others are what an older store may be of) or a `.mom` |
| `StoreURL` | a folder: each database's store is a SQLite file in it (`private.sqlite`, `public.sqlite`), made when first needed |
| `StoreKind`, `StoreLocation`, `StoreSchema` | the server's data in a database server instead of files: `postgresql` or `mysql`, its connection URL, and a prefix for the names made there ([The server's data in a database server](#the-servers-data-in-a-database-server)). GNUstep only |
| `StorePasswordEnvironment` | the environment variable that has the connection's password, so that it is not in `StoreLocation` |
| `PublicWriters` | who changes and deletes a row of a public database: `creator` (the default: the user who made it) or `everyone` ([Who sees what](#who-sees-what)) |
| `PublicPermissions` | a permissions file for the public databases, in place of that rule |
| `ShareURL` | what a share's link begins with, the app's own scheme: `notes://share/` ([Sharing](#sharing)) |
| `ServiceRoot` | the container's service root, as the apps are told it: the public URL the server is reached at. Default `http://127.0.0.1:<Port>/` |
| `Port`, `Localhost` | default 8080, on loopback only (`Localhost NO`: every address) |
| `TrustedUserHeader`, `ProxySecretHeader`, `ProxySecretEnvironment` | who is asking, from a header a proxy sets once it has signed them in |
| `JWTIssuer`, `JWTAudience`, `JWTKeysURL` | or from the access token a device sends, a JWT of this issuer |
| `IntrospectionEndpoint`, `IntrospectionClientID`, `IntrospectionSecretEnvironment` | or any access token, asked about at the provider |
| `RequiredScopes` | scopes every token needs |
| `AllowAnonymous` | `YES`: a request that names no one is answered too, once a sign-in is set |
| `AllowAnonymousMetadata` | `NO`: `$metadata` too is refused to one not signed in. Default `YES`: a device reads there how to sign in |
| `MaxPageSize`, `MaxPageBytes` | what one response holds, the rest a next link away |
| `HistoryRetention` | seconds each store's history of changes is kept ([below](#history-and-a-new-version-of-the-model)). Default: all of it |
| `UnifiedPushServers` | push servers notifications may be sent through, as URLs an endpoint may begin with, apart by spaces or commas ([Notifications](notifications.md#unifiedpush)). Default: none |
| `APNsKey`, `APNsKeyID`, `APNsTeamID`, `APNsTopic` | sending through Apple's push service: the key's file (`.p8`), its ID, the team's ID, the apps' bundle identifiers ([Notifications](notifications.md#apples-push-service)) |
| `APNsServer` | another address than Apple's push service, for a proxy or a test |
| `TenantClaim` | where a sign-in says which tenants a user belongs to ([Tenants](#tenants)). Default `groups` |
| `Administrators` | who may use the admin API: their sign-in's subjects, apart by spaces or commas |
| `DefaultDatabases` | `NO`: only tenants are served, not the server's own two databases at the service root. Default `YES` |

Every other setting is HTTPServerKit's (ODataKit's `HSApplication.h`):
`HealthPath`, `ReadyPath`, `AccessLog`, `Metrics`, `AdminPort`,
`OTLPEndpoint`, `CORSOrigins`, and the rest. It listens for plain HTTP, and
is meant to sit behind a reverse proxy that has the certificate (ODataKit's
`Server/Examples` has nginx, Caddy and systemd files for its own
`ois-serve` to start from).

It serves until SIGINT or SIGTERM, logs to standard error, and exits 0 on a
clean stop, 1 on settings it cannot use. `GET /health` answers whether it
is up, `GET /ready` whether both stores and the list of tenants answer.

## In Docker

The image `ghcr.io/ashalkhakov/freecloudkit-server` (amd64, arm64) has
`fcl-serve` in it, with the PostgreSQL and MySQL stores, and `momc`, the
model compiler. It has no shell. Each release publishes one under its
version, `:0.1.0`; `:latest` is the newest that is not a pre-release. To
build it yourself, from the repository's root:
`docker build -f Docker/server.Dockerfile -t freecloudkit-server .`

It needs your app's compiled model. Compile it with the image's `momc`:

```sh
docker run --rm --user "$(id -u)" -v "$PWD":/work --entrypoint /app/momc \
  ghcr.io/ashalkhakov/freecloudkit-server:<version> /work/Notes.xcdatamodeld /work/Notes.momd
```

Then run the server, the model mounted at `/model.momd` and the data in a
volume:

```yaml
# compose.yaml
services:
  notes:
    image: ghcr.io/ashalkhakov/freecloudkit-server:<version>
    ports: [ "127.0.0.1:8080:8080" ]      # for the reverse proxy
    volumes:
      - ./Notes.momd:/model.momd:ro
      - notes:/data
    environment:
      FCL_SERVICE_ROOT: https://cloud.example.org/notes/
      FCL_JWT_ISSUER: https://id.example.org/realms/home
      FCL_JWT_AUDIENCE: notes
volumes:
  notes:
```

Every [setting](#settings) is an environment variable: `FCL_` and its
name, words apart by `_` (`JWTIssuer` is `FCL_JWT_ISSUER`, `StoreKind`
`FCL_STORE_KIND`). The image sets `FCL_MODEL`, `FCL_STORE_URL` (`/data`),
`FCL_PORT` (8080) and `FCL_LOCALHOST` (`NO`). It runs as user 10001: a
folder mounted at `/data` in place of a volume has to be writable by it.

## Signing in with Keycloak

Any OpenID Connect provider with the device flow will do; these are
Keycloak's steps. CI runs the image against a Keycloak set up this way
([Tests/keycloak](../Tests/keycloak/notes-realm.json)).

1. **A client for the app.** In your realm, Clients → Create client: an ID
   (`notes`), *Client authentication* off, and *OAuth 2.0 Device
   Authorization Grant* on. It needs no redirect URI: a user signs in by a
   code entered in any browser. The app is told the ID as its container's
   `ClientID` ([container.md](container.md#tell-the-app-where-the-server-is)).
2. **The audience.** Keycloak does not name a client in its own tokens. In
   the client's *Client scopes* → `notes-dedicated` → Add mapper → By
   configuration → **Audience**: *Included Client Audience* `notes`, *Add
   to access token* on. Then set `JWTAudience notes`, and the server
   refuses tokens made for anything else. With the setting and no mapper it
   refuses every token (401).
3. **The server.** `JWTIssuer` is the realm's address,
   `https://id.example.org/realms/home`. The server and the devices have to
   reach Keycloak at that same address: the server compares it with the
   one Keycloak says is its own.
4. **Groups, for [tenants](#tenants).** Add another mapper to the client:
   **Group Membership**, *Token Claim Name* `groups`, *Full group path*
   off (on, a group is `/staff`, and a tenant's `Group` has to say so too),
   *Add to access token* on.
5. **[FreeCloudKitAdmin](#freecloudkitadmin).** A second client, `fcl-admin`,
   as in step 1, with an Audience mapper whose *Included Client Audience*
   is still `notes`: it is the same server's token. The server's
   `Administrators` are users by their ID, shown on a user's page in
   Keycloak, not by name or e-mail address.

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
OData service of its own over a store of its own. A third, at `…/shared/`,
has no store: it serves the private database's rows that their owners share
with whoever asks. (A database that is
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

**The public database is one set of rows**, everyone's the server lets in
to read and to add to. A row is changed and deleted only by the user who
made it, as a record of CloudKit's public database is; anyone else is
answered 403. Two settings change that:

- `PublicWriters everyone`: whoever is signed in changes and deletes every
  row.
- `PublicPermissions <file>`: a permissions file
  ([ODataKit's](https://github.com/ashalkhakov/ODataKit/blob/master/docs/permissions.md))
  says who reads, adds, changes and deletes what, in place of the rule
  above. A rule can use what the server keeps of a row, for example
  `update = ( { where = "fclCreator IN $user"; }, { where = "pinned == YES"; } );`.
  A file that does not fit the model stops the server from starting. For
  apps that subscribe to the public database it must also let users use
  the entity `FCLSubscription` ([Notifications](notifications.md#what-it-says)).

A row that no one is known to have made (written with no sign-in, or by a
build of the server from before it kept this) is anyone's to change.

**What the server keeps of every row**, in both databases: when it was
made and last changed, and who did (`fclCreationDate`,
`fclModificationDate`, `fclCreator`, `fclModifier`), and the record zone
it is in (`fclZone`). The server writes them; a request can read, filter
and sort by them (`$orderby=FclModificationDate desc`) and cannot set
them. An app reads them as a record's `creationDate`, `modificationDate`,
`creatorUserRecordID` and `lastModifiedUserRecordID`
([records.md](records.md)). A device's own Core Data model has none of
them. Each database also answers `CurrentUser()`, a function: the subject
of whoever asks.

**How the model's attributes are served.** A Binary attribute with Allows
External Storage is marked in `$metadata` with the annotation
`FreeCloudKit.Asset`, which is how an app's `CKDatabase` knows to give it
as a `CKAsset`; on the wire it is an `Edm.Binary` property like any
other. A Transformable attribute whose User Info says `OData.type` =
`Collection(Edm.String)` (or another element type) is served as a
collection, and one that says `Edm.GeographyPoint` as a point (GeoJSON);
an app reads them as a list and a `CLLocation`
([records.md](records.md#lists)). A `$filter` that asks inside a
collection (`Tags/any(t:t eq 'sea')`) or for a distance
(`geo.distance(Place, geography'SRID=4326;POINT(-122.3 47.6)') lt 5000`)
is evaluated in the server's memory over the rows the rest of the filter
leaves, at most 10 000 of them, unless the model lets the database do it:

<a id="lists-and-locations-a-database-can-search"></a>
**Lists and locations a database can search.** A server on GNUstep hands
such a filter to its database (SQLite, PostgreSQL, MySQL or MariaDB), with
no limit on the rows, when the model says how the value is kept:

- a list: `CDArrayElementType` in the attribute's User Info, beside
  `OData.type`. It is `String` for `Collection(Edm.String)`, `Integer 64`
  for `Edm.Int64`, `Double` for `Edm.Double`, `Boolean` for `Edm.Boolean`
  and `Date` for `Edm.DateTimeOffset`;
- a location: a composite attribute with the Double elements `latitude`,
  `longitude` and `altitude` in place of a Transformable one.

You can mark a list of a store that has data: the server rewrites the
column the next time it starts. The SQLite file can then no longer be read
by Apple's Core Data, so it cannot be moved to a server on macOS. Changing
a Transformable location to a composite one does not bring the stored
locations over: add the composite attribute beside the old one and copy
them in your app. Sorting by distance in SQLite, and everything on macOS,
is still done in memory. Apps need no change.

**Record zones.** The private database also keeps the zones each user
created (`CKModifyRecordZonesOperation`, [records.md](records.md#zones))
as rows of a set of the server's own, `FCLRecordZone`: a row has the
zone's name, and belongs to its user like any other row. A request says
which zone it is about in the header `FCL-Zone: <name>`; without the
header it is about the default zone. It sees that zone's rows and no
others, and a row it creates is in that zone for good. Creating a row in
a zone the user does not have is refused (400), and so is a second zone
of the same name (409). Deleting a zone's row deletes the zone's records.
A device's sync sends no such header, so devices have the default zone's
rows only.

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
  next user ([container.md](container.md#when-the-account-changes)), so the first user's rows do not stay on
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

## Sharing

A user can share records of their private database with other users of the
same server, or of the same tenant ([in an app](container.md#sharing-objects-with-other-users),
[with the record API](records.md#sharing)).

**Who can be invited.** Anyone, by an exact e-mail address or user record
ID. Someone who has never signed in can be invited by their address: the
share is theirs when they sign in with it. The server takes the address and
the name from the sign-in (the claims `email` and `name`, or
`preferred_username`). An address the sign-in marks as not verified
(`email_verified` false) is ignored. A sign-in that gives no address allows
inviting by record ID only. Behind a proxy (`TrustedUserHeader`), name the
headers it puts them in:
`-TrustedClaimHeaders '{ email = "X-Email"; name = "X-Name"; }'`.

**Who can be found.** One user asks about one exact address or ID and is
told that user's ID and name. Nobody can list users. Tenants have separate
users: one tenant's are never found from another.

**The link** opens the app; the server has no web page for it. Set
`ShareURL` to a URL scheme your app handles:

```sh
fcl-serve … -ShareURL notes://share/
```

A link is then `notes://share/<secret>`. With no `ShareURL` the library
makes `cloudkit-<container identifier>://share/<secret>`. The secret alone
lets nobody in: unless the owner opened the share to anyone with the link
(`publicPermission`), only those invited can accept it, and to others the
share does not exist.

Nothing can be shared on a server with no sign-in set, where everyone is the
same user.

## Tenants

A tenant is a client organisation with two databases of its own on the
same server, a private one and a public one, kept in storage of its own:
apart from every other tenant's, and from the server's own two.

A tenant named `acme` is served under its name. On a server whose service
root is `https://cloud.example.org/notes/`, its devices are told the
service root `https://cloud.example.org/notes/acme/`, and ask for
`…/acme/private/` and `…/acme/public/`. Nothing else changes for the app.
The server's own two databases stay where they were, at the service root
(or are not served at all: `DefaultDatabases NO`).

Tenants are added, changed and moved while the server runs, through its
[admin API](#the-admin-api) or the desktop app over it,
[FreeCloudKitAdmin](#freecloudkitadmin). No restart is needed. A tenant's
storage is opened when one of its devices first asks. One whose storage
does not open answers 503, with the reason in the server's log, and the
other tenants are served meanwhile.

### Who uses a tenant

Tenants need a sign-in: a server with none serves no tenant (403).

Each tenant has a group, and only users of that group use it. The server
reads a user's groups from their sign-in, where `TenantClaim` says
(default `groups`):

- with a token (`JWTIssuer`, `IntrospectionEndpoint`), the claim of that
  name: one group, or a list of them;
- with a proxy (`TrustedUserHeader`), the `X-Forwarded-Groups` header the
  proxy sets, groups apart by commas. It arrives as the claim `groups`, so
  leave `TenantClaim` as it is.

A signed-in user who is not of the tenant's group is refused (403),
whatever they ask for. This check is always made; there is no setting to
turn it off. Inside a tenant it is as in the server's own databases: each
user has their own rows in the private database, and all the tenant's
users share its public one ([Who sees what](#who-sees-what)).

### Where a tenant is kept

| `StoreKind` | `StoreLocation` | What is made |
|---|---|---|
| `sqlite` (the default) | empty, or a folder on the server | `private.sqlite` and `public.sqlite` in that folder; with no folder, in `<StoreURL>/tenants/<name>/` |
| `postgresql` | a connection URL: `postgresql://user:password@host:5432/database` | two schemas in that database, `<StoreSchema>_private` and `<StoreSchema>_public` (`fcl_private`, `fcl_public` when `StoreSchema` is empty) |
| `mysql` (MySQL 8, MariaDB 11) | a connection URL: `mysql://user:password@host:3306/database` | two databases, `<StoreSchema>_private` and `<StoreSchema>_public`; with no `StoreSchema`, named after the URL's database |

Schemas and databases are made when first needed, so the database user
has to be allowed to make them. Give each tenant a `StoreSchema` of its
own when several share one database server.

PostgreSQL and MySQL are FreeCoreData's SQL stores, which are marked
experimental there. They are in the GNUstep build only (`libpq` and
`libmariadb` installed): a server built on macOS, on Apple's Core Data,
keeps tenants in SQLite files and refuses the other kinds.

A connection URL's password is taken out of the URL when the tenant is
saved. The server keeps it in its list of tenants (`tenants.sqlite` in
`StoreURL`, a file only the server's user can read; or the `_tenants`
schema of the server's own database server), and no answer of the admin
API has it again. To change it, write the same URL with the new
password.

When the app's model gains a version, a tenant in SQLite files is brought
over as the server's own stores are (below). One in a database server is
changed in place when it is first opened: entities and properties added,
removed or renamed, and types widened. Any other change is refused, and
the tenant answers 503.

### The admin API

An OData service at `<ServiceRoot>admin/`. Who may use it:

- on a server with a sign-in, the users `Administrators` names (their
  sign-in's subject). Everyone else is refused (403);
- on a server with no sign-in, anyone, but only while it listens on
  loopback alone (`Localhost YES`, the default): from the server's own
  machine.

```sh
# add a tenant in a PostgreSQL database
curl -X POST https://cloud.example.org/notes/admin/Tenants \
     -H 'Authorization: Bearer …' -H 'Content-Type: application/json' \
     -d '{"Name": "acme", "DisplayName": "Acme Ltd", "Group": "acme-staff",
          "StoreKind": "postgresql", "StoreSchema": "acme",
          "StoreLocation": "postgresql://fcl:secret@db.example.org/tenants"}'

# ask the server to open both its databases now
curl -X POST …/admin/CheckTenant -d '{"Name": "acme"}' …
# {"value": {"Ready": true, "Private": "ready", "Public": "ready"}}
```

| | |
|---|---|
| `Tenants` | the tenants: `Name` (the key), `DisplayName`, `Group`, `StoreKind`, `StoreLocation`, `StoreSchema`, `Enabled`, `Created` |
| `CheckTenant` | an action, `{"Name": …}`: both databases opened now, and what came of each |
| `MoveTenant` | an action, `{"Name": …, "StoreKind": …, "StoreLocation": …, "StoreSchema": …}`: the tenant [moved to other storage](#moving-a-tenant) |

A name is 1 to 63 lower-case letters, digits and hyphens, starting with a
letter or a digit, and not one of the server's own paths (`private`,
`public`, `shared`, `admin`, `tenants`, `health`, `ready`, `metrics`). It
is part of the devices' address, so it does not change once the tenant is
saved. `DisplayName`, `Group` and `Enabled` can be changed at any time
(`PATCH …/admin/Tenants('acme')`), and take effect at the next request: a
tenant that is not enabled answers 503. A tenant's storage changes only
by moving it.

Deleting a tenant stops serving it. Its data stays where it is kept.

### Moving a tenant

`MoveTenant` copies a tenant's two databases from the storage it has to
another: from SQLite files to PostgreSQL, from one database server to
another, to another folder.

1. The tenant stops being served (503). Requests under way are let finish.
2. Every row is copied as it is, with whose it is and its sync history
   (version vectors, remembered deletions).
3. The tenant's entry is changed to the new storage, and it is served
   again. The action answers with how many rows went.

The new storage has to be empty: rows already there are never written
over, and the move is refused. If a copy fails, the tenant stays where it
was. The storage it had is left as it was; delete it once you are sure of
the move.

The devices need nothing done. Each is told, at its next sync, that its
place in the old storage's history is gone, reads the tenant's data whole
again, and sends what it had not sent yet.

### FreeCloudKitAdmin

A desktop app for the admin API, for macOS and GNUstep
([Apps/Admin](../Apps/Admin)): the tenants in a list, and the one chosen
beside it, to add, change, check, move and remove. Releases carry it as a
zip for macOS and an AppImage for Linux (which has `fcl-serve` in it too:
`FreeCloudKitAdmin-….AppImage --server -Model …`). `make` builds it with
the rest ([building.md](building.md)).

It asks for the server's address, the one its devices are given
(`cloud.example.org/notes/`), and signs in as the server asks:

- a server on this computer's loopback with no sign-in lets it in as it
  is, to try things out;
- a server with tokens (`JWTIssuer`) has it sign in by OpenID Connect's
  device flow: the app shows a code and a page, and you sign in there in
  any browser. The identity provider needs a public client for it with
  the device flow on, named `fcl-admin` (or what the app's `FCAClientID`
  default names), whose tokens the server accepts. Whoever signs in has
  to be one of the server's `Administrators`.

It cannot sign in through a proxy that signs users in itself
(`TrustedUserHeader`); use the admin API directly there, with what the
proxy asks.

## The stores, and a new version of the model

With `StoreURL` alone, each database's store is a SQLite file with
persistent history (delta links are read from it): do not delete its
history, and back up the folder as a whole (`*.sqlite`, `-wal`, `-shm`,
and the hidden `_SUPPORT` folders of large values). The folder has the
list of tenants in it too (`tenants.sqlite`), and the tenants kept in the
server's own files (`tenants/`).

### The server's data in a database server

On GNUstep the server can keep everything of its own in PostgreSQL, MySQL
or MariaDB instead: the private and the public database at the service
root, and the list of tenants.

```sh
FCL_STORE_PASSWORD=… fcl-serve -Model Notes.momd \
  -StoreKind postgresql -StoreLocation postgresql://notes@db.example.org/notes \
  -StoreSchema notes -StorePasswordEnvironment FCL_STORE_PASSWORD \
  -ServiceRoot https://cloud.example.org/notes/ -TrustedUserHeader X-Forwarded-User
```

| Setting | What |
|---|---|
| `StoreKind` | `sqlite` (the default: files in `StoreURL`), `postgresql`, or `mysql` (MySQL and MariaDB) |
| `StoreLocation` | the connection URL: `postgresql://user:password@host/database`, `mysql://user:password@host/database` |
| `StoreSchema` | what the names made there start with. Default `fcl`; for `mysql`, the URL's database name |
| `StorePasswordEnvironment` | the environment variable the password is read from, in place of one in the URL (which a process list shows) |

The server makes three PostgreSQL schemas in the URL's database, or three
MySQL databases: `<schema>_private`, `<schema>_public` and
`<schema>_tenants`. The user it connects as has to be allowed to make
them. They are the same stores a tenant's are
([Where a tenant is kept](#where-a-tenant-is-kept)), with the same
limits. Back them up with the database server's own tools.

`StoreURL` can be left out then, and the server writes no file at all. A
tenant of kind `sqlite` with no folder of its own would be kept in
`StoreURL`: with none, that tenant does not open (`CheckTenant` says why),
so give such a tenant a folder, or keep it in a database server too.

A server that cannot open the kind does not start, and says why: a wrong
connection URL, a missing password, or a build that has no SQL stores (the
macOS build, which keeps files only).

To take a server that has files to a database server, there is no tool
yet for its own two databases: tenants are moved with
[`MoveTenant`](#moving-a-tenant).

### History, and a new version of the model

A device's place in a database's changes is a place in that store's
history, and so is a change token of the record API. When a store is
replaced by another (a backup restored, a tenant moved), its devices are
told so at their next sync and read the database whole again, and a
change token fails with `CKErrorChangeTokenExpired`.

The history grows with every change. `HistoryRetention` (in seconds)
deletes what is older, in the background as requests come. A device that
was away for longer then reads its database whole again, and a change
token older than that expires. Set it to longer than your devices are
ever offline (30 days is `2592000`). Without the setting nothing is
deleted.

When the app's model gains a version, start the server with the new
compiled model (the `.momd`, which has the older versions in it too). A
store made with an older version is brought to the current one before it
is opened: its model is looked for among the versions, each made ready the
same way, and the store carried over whole (`NSMigrationManager`, an
inferred mapping), its history and its rows' owners with it. The store
before is kept beside it as `private.sqlite.old` (and `public.sqlite.old`)
until the next time. A store in a database server is changed in place
instead, as a tenant's is. A store made by an older `fcl-serve`, from
before it kept each row's dates and users or the record zones, is brought
up to date the same way the first time this build opens it. A store of a model that is no version of the compiled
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

Subscriptions are rows of `FCLSubscription`, and the devices push services
reach rows of `FCLPushDevice`, two entities `fcl-serve` adds to the model.
A running app asks `Notifications(Since='…')`, a function of the private
database whose answer waits until there is something to say. A service
without them works for everything else: the devices poll it.

Sharing uses rows of `FCLShare` in the private database (`FCL-Zone` and
`FCL-Zone-Owner` say which zone a request is about), the functions
`Sharing()`, `User(Subject='…', EMail='…')` and, in the shared database,
`Share(Secret='…')`, and two actions: `AcceptShare(Secret)` there, and
`MoveRecords(Zone, Records)` in the private one, with which a Core Data
container puts objects into a share's zone
([FCLServerDatabase.h](../Server/FCLServerDatabase.h)). On a service
without them sharing fails with an error, and everything else works.

## What is not there

- A database server on macOS: that build keeps SQLite files only, for the
  server's own databases and for tenants.
- A tool that moves the server's own two databases from files to a
  database server. A tenant's are moved with `MoveTenant`.
- A limit on how many tenants' stores are open at once: each stays open
  once it has been asked for.
- A web interface for the admin API (there is the desktop app), and a way
  for the app to sign in through a proxy.
- Deleting a removed or moved tenant's data: it is left where it was.
- A way to give the rows no one owns to a user, or to move a user's rows
  to another subject.
- Several server processes over one database telling each other's devices
  of changes ([Notifications](notifications.md#limits)).
- ODataSync's peer tokens.
