# The server apps sync with

`fcl-serve` is one server for all of your apps. Each app has a container
on it, by the identifier it has for iCloud (`iCloud.org.example.Notes`),
with a private, a public and a shared database of its own. The server
starts with no app's model. You deploy each app's to its container, as you
deploy a schema to iCloud: [in the admin app](#the-admin-app), with
[`fcltool`](#deploying-a-model), or from the app itself.

```sh
fcl-serve -StoreURL /var/lib/freecloudkit -Port 8080 \
          -ServiceRoot https://cloud.example.org/ \
          -JWTIssuer https://id.example.org/realms/home -JWTAudience freecloudkit \
          -Administrators 5f0c…
```

Open `https://cloud.example.org/` in a browser, sign in, and add a
container by choosing the app's compiled model. Then tell the devices the
server's address once, for every app
([container.md](container.md#tell-the-app-where-the-server-is)).

`make` (or `make -f Makefile.apple`: `build/fcl-serve`) builds it with the
library, and on GNUstep `make install` installs it.

## Settings

From the property list `-Config` names, the environment (`FCL_PORT`,
`FCL_MODEL`, `FCL_STORE_URL`, …) and the command line, a later one winning.

| Setting | What |
|---|---|
| `StoreURL` | a folder the data is kept in, as SQLite files: a container's in `containers/<identifier>/`, made when first needed |
| `StoreKind`, `StoreLocation`, `StoreSchema` | the server's data in a database server instead of files: `postgresql` or `mysql`, its connection URL, and a prefix for the names made there ([The server's data in a database server](#the-servers-data-in-a-database-server)). GNUstep only |
| `StorePasswordEnvironment` | the environment variable that has the connection's password, so that it is not in `StoreLocation` |
| `PublicWriters` | who changes and deletes a row of a public database: `creator` (the default: the user who made it) or `everyone` ([Who sees what](#who-sees-what)) |
| `PublicPermissions` | a permissions file for the public databases, in place of that rule; or a folder with one for each container that needs it, `<identifier>.json` |
| `ShareURL` | with `Model`: what a share's link begins with ([Sharing](#sharing)). A container deployed to has its own, set in the admin app |
| `ServiceRoot` | the server's address, as the apps are told it: the public URL it is reached at. Default `http://127.0.0.1:<Port>/` |
| `Port`, `Localhost` | default 8080, on loopback only (`Localhost NO`: every address) |
| `TrustedUserHeader`, `ProxySecretHeader`, `ProxySecretEnvironment` | who is asking, from a header a proxy sets once it has signed them in |
| `JWTIssuer`, `JWTAudience`, `JWTKeysURL` | or from the access token a device sends, a JWT of this issuer |
| `IntrospectionEndpoint`, `IntrospectionClientID`, `IntrospectionSecretEnvironment` | or any access token, asked about at the provider |
| `RequiredScopes` | scopes every token needs |
| `ClientID` | the client the apps sign in as at the identity provider. The server tells each app, so nobody has to type it in. Default: what `JWTAudience` names |
| `AllowAnonymous` | `YES`: a request that names no one is answered too, once a sign-in is set |
| `AllowAnonymousMetadata` | `NO`: `$metadata` too is refused to one not signed in. Default `YES`: a device reads there how to sign in |
| `MaxPageSize`, `MaxPageBytes` | what one response holds, the rest a next link away |
| `HistoryRetention` | seconds each store's history of changes is kept ([below](#history-and-a-new-version-of-the-model)). Default: all of it |
| `UnifiedPushServers` | push servers notifications may be sent through, as URLs an endpoint may begin with, apart by spaces or commas ([Notifications](notifications.md#unifiedpush)). Default: none |
| `APNsKey`, `APNsKeyID`, `APNsTeamID`, `APNsTopic` | sending through Apple's push service: the key's file (`.p8`), its ID, the team's ID, the apps' bundle identifiers ([Notifications](notifications.md#apples-push-service)) |
| `APNsServer` | another address than Apple's push service, for a proxy or a test |
| `TenantClaim` | where a sign-in says which tenants a user belongs to ([Tenants](#tenants)). Default `groups` |
| `Administrators` | who manages the server: their sign-in's subjects, apart by spaces or commas; `*` is everyone who reaches it ([Who manages what](#who-manages-what)) |
| `ContainerCreators` | who adds containers: `administrators` (the default) or `everyone` who signs in |
| `Console` | `NO`: the admin app is not served to browsers. Default `YES`, where it is installed with the server |
| `ConsoleFolder` | the folder it is in, in place of the installed one |
| `ConsoleClientID` | the client it signs in as at the identity provider. Default `fcl-admin` |
| `Model` | a compiled model (`.momd`, `.mom`) for [a server of one app](#a-server-of-one-app) |
| `DefaultDatabases` | with `Model`, `NO`: only tenants have its databases. Default `YES` |

Every other setting is HTTPServerKit's (ODataKit's `HSApplication.h`):
`HealthPath`, `ReadyPath`, `AccessLog`, `Metrics`, `AdminPort`,
`OTLPEndpoint`, `CORSOrigins`, and the rest. It listens for plain HTTP, and
is meant to sit behind a reverse proxy that has the certificate (ODataKit's
`Server/Examples` has nginx, Caddy and systemd files for its own
`ois-serve` to start from).

It serves until SIGINT or SIGTERM, logs to standard error, and exits 0 on a
clean stop, 1 on settings it cannot use. `GET /health` answers whether it
is up, `GET /ready` whether its stores and its lists of containers and
tenants answer.

## In Docker

The image `ghcr.io/ashalkhakov/freecloudkit-server` (amd64, arm64) has
`fcl-serve` in it, with the PostgreSQL and MySQL stores and the admin app;
`fcltool`, which deploys a model; and `momc`, the model compiler. It has no
shell. Each release publishes one under its version, `:0.1.0`; `:latest` is
the newest that is not a pre-release. To build it yourself, from the
repository's root:
`docker build -f Docker/server.Dockerfile -t freecloudkit-server .`

```yaml
# compose.yaml
services:
  freecloudkit:
    image: ghcr.io/ashalkhakov/freecloudkit-server:<version>
    ports: [ "127.0.0.1:8080:8080" ]      # for the reverse proxy
    volumes: [ "data:/data" ]
    environment:
      FCL_SERVICE_ROOT: https://cloud.example.org/
      FCL_JWT_ISSUER: https://id.example.org/realms/home
      FCL_JWT_AUDIENCE: freecloudkit
      FCL_ADMINISTRATORS: 5f0c…           # your user's ID at the provider
volumes:
  data:
```

Every [setting](#settings) is an environment variable: `FCL_` and its
name, words apart by `_` (`JWTIssuer` is `FCL_JWT_ISSUER`, `StoreKind`
`FCL_STORE_KIND`). The image sets `FCL_STORE_URL` (`/data`), `FCL_PORT`
(8080) and `FCL_LOCALHOST` (`NO`). It runs as user 10001: a folder mounted
at `/data` in place of a volume has to be writable by it.

In the image the server listens on every address, so it needs a sign-in
before anyone can manage it: without one nobody can be told apart, and the
admin app says so. (To try it on a network you trust, with no sign-in:
`FCL_ADMINISTRATORS: "*"`.)

An Xcode project's build, and a GNUstep app, have the compiled model in
them. To compile one by itself, use the image's `momc`:

```sh
docker run --rm --user "$(id -u)" -v "$PWD":/work --entrypoint /app/momc \
  ghcr.io/ashalkhakov/freecloudkit-server:<version> /work/Notes.xcdatamodeld /work/Notes.momd
```

## Signing in with Keycloak

Any OpenID Connect provider with the device flow will do; these are
Keycloak's steps. CI runs the image against a Keycloak set up this way
([Tests/keycloak](../Tests/keycloak/notes-realm.json)).

1. **A client for the apps.** In your realm, Clients → Create client: an ID
   (here `notes`; one client can serve all of your apps), *Client authentication* off, and *OAuth 2.0 Device
   Authorization Grant* on. It needs no redirect URI: a user signs in by a
   code entered in any browser. The server tells the apps this ID: it is
   what `JWTAudience` names in the next step, or the `ClientID` setting if
   the two differ.
   Users need Keycloak's `offline_access` role, so that they stay signed in;
   it is among a realm's default roles, which a user made in the console
   has and one imported from a file may lack.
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
5. **[The admin app](#the-admin-app).** A second client, `fcl-admin`, with an
   Audience mapper whose *Included Client Audience* is still `notes`: it is
   the same server's token. For the browser, turn *Standard flow* on, with
   the app's address as a *Valid redirect URI*
   (`https://cloud.example.org/console/`) and the server's as a *Web origin*
   (`https://cloud.example.org`). For the desktop app, turn *OAuth 2.0
   Device Authorization Grant* on. The server's `Administrators` are users
   by their ID, shown on a user's page in Keycloak, not by name or e-mail
   address.

## Containers

A container is one app's databases. Its identifier is the one the app has
in its source: letters, digits, `-` and dots, with at least one dot. On a
server at `https://cloud.example.org/`:

| | |
|---|---|
| `https://cloud.example.org/iCloud.org.example.Notes/` | the container's address, its service root |
| `…/private/`, `…/public/`, `…/shared/` | its databases, each an OData service. The shared one has no store: it serves the private database's rows that their owners share with whoever asks |
| `…/schema` | the schema deployed to it |

One app's containers know nothing of another's: a user of two apps has
their own rows in each.

### Deploying a model

A container comes to be when a model is first deployed to it. When the
app's model gains entities or attributes, deploy it again, before you
release the app. There are three ways:

- **The admin app**: Add…, or Deploy a Model…, and choose the compiled
  model. In a browser, which cannot choose a folder, that is the current
  version's `.mom` inside the `.momd`. It lists what will change before
  anything does.
- **The command line**:

  ```sh
  fcltool deploy Notes.momd -Server https://cloud.example.org/ -Container iCloud.org.example.Notes -DryRun YES
  fcltool deploy Notes.momd -Server https://cloud.example.org/ -Container iCloud.org.example.Notes
  fcltool export -Server https://cloud.example.org/ -Container iCloud.org.example.Notes > Notes.json
  ```

  It takes a `.momd`, a `.mom`, an app with one in it, or a saved schema
  (`.json`). It signs in through a browser; a script gives it a token
  (`-TokenEnvironment <variable>`).
- **The app**, in a development build, signed in as someone who manages the
  container: `-initializeCloudKitSchemaWithOptions:error:`, as with iCloud
  ([container.md](container.md#deploy-the-apps-model)).

The rules are iCloud's production ones:

- **A schema only grows.** New entities, attributes and relationships are
  added. What a model no longer has stays at the server, so the app's older
  versions go on working, and the deployment says what was kept. Changing
  an attribute's type, or what a relationship leads to, is refused.
- **A released app never changes the schema.** One whose model has
  something that is not deployed yet does not sync, and its event's error
  says what is missing. It syncs once the model is deployed.
- **There is no separate development copy.** Try a model in a second
  container, such as `iCloud.org.example.Notes.dev`, and point your
  development build at that one.

While a deployment changes the stores, the container answers 503, and its
devices wait. If a store cannot be brought to the new schema, the container
goes on with the one it had, and you are told why.

What is deployed is the model without what only the app uses: entities
that stay on the device (`ODataSync.direction` = `local`), transient and
fetched properties, validation rules and class names. An app that uses the
record API alone, with no Core Data store, deploys a model file the same
way: its entities are the record types.

### Who manages what

| | Containers | Tenants |
|---|---|---|
| An administrator (`Administrators`) | all of them: add, deploy to, name, give to an owner, disable, remove | all of them |
| A container's owner | their own: deploy to, name, remove | none |
| Anyone else who signs in | none; with `ContainerCreators everyone` they add containers of their own | none |

An administrator gives a container to a user by the subject their sign-in
has (in Keycloak, the user's ID). On a server with no sign-in, whoever
reaches it is an administrator, but only while it listens on loopback alone
(`Localhost YES`, the default): from the server's own machine. To open such
a server to a whole network, set `Administrators` to `*`; everyone on that
network then manages it, and shares one private database in each container.

Removing a container stops serving it. Its data and its schema stay where
they are kept, and deploying to the same identifier again goes on with
them.

## Who sees what

**The private database keeps each signed-in user's rows apart.** Whoever
asks is who the server's sign-in found (the principal's subject: the
proxy's header, or the token's `sub`). They see the rows that are theirs
and no others, however a row is reached: a set read, a row by its key,
through a relationship, in a delta. A row a write of theirs makes is
theirs. A row of someone else's is not there for them: asked for by its
key, it is a 404.

How: the server makes the model ready as a container on a device makes its
own (each entity its record name, its version vector and its stamp;
[FCLModel.h](../Source/FreeCloudKit/include/FreeCloudKit/FCLModel.h)). In
the private database's model each entity has one attribute more,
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

**The link** opens the app; the server has no web page for it. In the
admin app, set the container's *Share links* to a URL scheme your app
handles, such as `notes://share/`. A link is then
`notes://share/<secret>`. With none set the library
makes `cloudkit-<container identifier>://share/<secret>`. The secret alone
lets nobody in: unless the owner opened the share to anyone with the link
(`publicPermission`), only those invited can accept it, and to others the
share does not exist.

Nothing can be shared on a server with no sign-in set, where everyone is the
same user.

## Tenants

A tenant is a client organisation with databases of its own on the same
server, kept in storage of its own: apart from every other tenant's, and
from the server's own. A tenant has every app's container, each with the
same schema as the server's own one, and data of its own in it.

A tenant named `acme` is served under its name. On a server at
`https://cloud.example.org/`, its devices are told that their server is
`https://cloud.example.org/acme/`, and a container is at
`https://cloud.example.org/acme/iCloud.org.example.Notes/`. Nothing else
changes for the apps.

Tenants are added, changed and moved while the server runs, in the
[admin app](#the-admin-app) or through the [admin API](#the-admin-api) it
uses. No restart is needed. A tenant's storage is opened when one of its
devices first asks. One whose storage does not open answers 503, with the
reason in the server's log, and the other tenants are served meanwhile.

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
| `sqlite` (the default) | empty, or a folder on the server | `containers/<identifier>/` in that folder, with `private.sqlite` and `public.sqlite`; with no folder, in `<StoreURL>/tenants/<name>/` |
| `postgresql` | a connection URL: `postgresql://user:password@host:5432/database` | two schemas in that database for each container, `<StoreSchema>_<container>_private` and `_public` (`fcl_…` when `StoreSchema` is empty) |
| `mysql` (MySQL 8, MariaDB 11) | a connection URL: `mysql://user:password@host:3306/database` | two databases for each container, named the same way; with no `StoreSchema`, after the URL's database |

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

When a model is deployed again, a tenant's stores of that container are
brought to it when they are next opened, as the server's own are.

### The admin API

An OData service at `<ServiceRoot>admin/`, for whoever
[manages something](#who-manages-what). Others are refused (403).

```sh
# add a tenant in a PostgreSQL database
curl -X POST https://cloud.example.org/admin/Tenants \
     -H 'Authorization: Bearer …' -H 'Content-Type: application/json' \
     -d '{"Name": "acme", "DisplayName": "Acme Ltd", "Group": "acme-staff",
          "StoreKind": "postgresql", "StoreSchema": "acme",
          "StoreLocation": "postgresql://fcl:secret@db.example.org/tenants"}'

# ask the server to open its databases now
curl -X POST …/admin/CheckTenant -d '{"Name": "acme"}' …
```

| | |
|---|---|
| `Containers` | the containers whoever asks manages: `Identifier` (the key), `DisplayName`, `Owner`, `ShareURL`, `Enabled`, `Created`, and what is deployed: `Version`, `Deployed`, `DeployedBy`, `RecordTypes`. One is added by deploying to it |
| `DeploySchema` | an action, `{"Identifier": …, "Schema": …, "Tries": …}`: a schema deployed, as `PUT <container>/schema` does; `Tries` `true`: only told what would change |
| `ContainerSchema(Identifier='…')` | a function: the schema a container has |
| `CheckContainer` | an action, `{"Identifier": …}`: its databases opened now, and what came of it |
| `Manager()` | a function: who asks, and what they may do |
| `Tenants` | the tenants: `Name` (the key), `DisplayName`, `Group`, `StoreKind`, `StoreLocation`, `StoreSchema`, `Enabled`, `Created` |
| `CheckTenant` | an action, `{"Name": …}`: its databases opened now, and what came of it |
| `MoveTenant` | an action, `{"Name": …, "StoreKind": …, "StoreLocation": …, "StoreSchema": …}`: the tenant [moved to other storage](#moving-a-tenant) |

A tenant's name is 1 to 63 lower-case letters, digits and hyphens, starting
with a letter or a digit, and not one of the server's own paths (`private`,
`public`, `shared`, `admin`, `console`, `tenants`, `health`, `ready`,
`metrics`). It is part of the devices' address, so it does not
change once the tenant is saved. `DisplayName`, `Group` and `Enabled` can
be changed at any time (`PATCH …/admin/Tenants('acme')`), and take effect
at the next request: a tenant that is not enabled answers 503. A tenant's
storage changes only by moving it.

Deleting a tenant stops serving it. Its data stays where it is kept.

### Moving a tenant

`MoveTenant` copies a tenant's databases, of every container, from the
storage it has to another: from SQLite files to PostgreSQL, from one database server to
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

## The admin app

FreeCloudKitAdmin is the app for whoever manages something on the server.
It is there twice, with the same windows:

- **in a browser**, served by the server itself at its own address
  (`https://cloud.example.org/`, which leads to `…/console/`). Nothing is
  installed on your computer. The Docker image has it; a server built from
  source has it once you build it ([building.md](building.md#the-admin-app-for-a-browser));
- **on the desktop**, for macOS and GNUstep ([Apps/Admin](../Apps/Admin)).
  Releases carry it as a zip for macOS, an installer for Windows and an
  AppImage for Linux (which has `fcl-serve` in it too:
  `FreeCloudKitAdmin-….AppImage --server -StoreURL …`). It asks for the
  server's address, the one its devices are given.

**Containers** lists the ones you manage. Add… makes one by deploying an
app's model to it. For the one chosen, you can deploy a newer model, save
its schema to a file, have its databases checked, and change what it is
shown as. An administrator also gives it an owner and can stop serving it.
**Tenants**, for administrators, is where tenants are added, checked,
moved and removed.

It signs in as the server asks:

| The server has | In a browser | On the desktop |
|---|---|---|
| no sign-in, on loopback | it lets you in, to try things out | the same |
| tokens (`JWTIssuer`) | the provider's own sign-in page, and back | OpenID Connect's device flow: the app shows a code and a page to enter it at |
| a proxy that signs users in (`TrustedUserHeader`) | the proxy has signed you in before the page opens | it cannot sign in there |

With tokens, the identity provider needs a public client for it,
`fcl-admin` (`ConsoleClientID` names another for the browser, the app's
`FCAClientID` default for the desktop): [Keycloak's
steps](#signing-in-with-keycloak). In a browser the sign-in is kept for the
tab, and gone when it is closed.

The server has no users and passwords of its own: whoever is to manage it
from another computer signs in with an OpenID Connect provider or through
a proxy.

## The stores, and a new version of the model

With `StoreURL` alone, each database's store is a SQLite file with
persistent history (delta links are read from it), in
`containers/<identifier>/` (the identifier in small letters): do not delete its history, and back up the
folder as a whole (`*.sqlite`, `-wal`, `-shm`, and the hidden `_SUPPORT`
folders of large values). The folder has the list of containers with their
schemas (`containers.sqlite`) and the list of tenants (`tenants.sqlite`) in
it too, and the tenants kept in the server's own files (`tenants/`).

### The server's data in a database server

On GNUstep the server can keep everything of its own in PostgreSQL, MySQL
or MariaDB instead: the containers' databases, and the lists of containers
and tenants.

```sh
FCL_STORE_PASSWORD=… fcl-serve \
  -StoreKind postgresql -StoreLocation postgresql://fcl@db.example.org/cloud \
  -StoreSchema cloud -StorePasswordEnvironment FCL_STORE_PASSWORD \
  -ServiceRoot https://cloud.example.org/ -TrustedUserHeader X-Forwarded-User
```

| Setting | What |
|---|---|
| `StoreKind` | `sqlite` (the default: files in `StoreURL`), `postgresql`, or `mysql` (MySQL and MariaDB) |
| `StoreLocation` | the connection URL: `postgresql://user:password@host/database`, `mysql://user:password@host/database` |
| `StoreSchema` | what the names made there start with. Default `fcl`; for `mysql`, the URL's database name |
| `StorePasswordEnvironment` | the environment variable the password is read from, in place of one in the URL (which a process list shows) |

The server makes PostgreSQL schemas in the URL's database, or MySQL
databases: `<schema>_containers` and `<schema>_tenants` for its lists, and
`<schema>_<container>_private` and `_public` for each container. The user it connects as has to be allowed to make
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
yet for its own databases: tenants are moved with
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

When a model is [deployed again](#deploying-a-model), each of the
container's stores is brought to it before it is opened. A SQLite store is
carried over whole (`NSMigrationManager`, an inferred mapping), its history
and its rows' owners with it, and the one before is kept beside it as
`private.sqlite.old` (and `public.sqlite.old`) until the next time. A store
in a database server is changed in place. A store made by an older
`fcl-serve`, from before it kept each row's dates and users or the record
zones, is brought up to date the same way the first time this build opens
it.

## A server of one app

With `Model`, the server has one app's databases at the service root
itself, from its compiled model, and nothing is deployed to them:

```sh
fcl-serve -Model Notes.momd -StoreURL /var/lib/notes \
          -ServiceRoot https://cloud.example.org/notes/ -TrustedUserHeader X-Forwarded-User
```

The app is told that address as its container's service root. The private
database is at `…/notes/private/`, the public one at `…/notes/public/`, in
`private.sqlite` and `public.sqlite` in `StoreURL` (or the schemas
`<schema>_private` and `<schema>_public`), and a tenant's at
`…/notes/<tenant>/private/`.

When the app's model gains a version, start the server with the new
compiled model (the `.momd`, which has the older versions in it too). A
store of a model that is none of its versions stops the server from
starting, with the store left as it was. A model may remove things here:
the server has what the model says, no more.

The Docker image of 0.1.0-beta.1 was such a server and set `FCL_MODEL` to
`/model.momd` itself. To go on with its data in a newer image, keep the
model mounted there and set `FCL_MODEL: /model.momd`.

Such a server can have containers beside it, deployed to as above. There is
no tool that moves its data into one.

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
- A tool that moves the server's own databases from files to a
  database server. A tenant's are moved with `MoveTenant`.
- A tool that moves a server of one app (`Model`) into a container.
- A limit on how many containers' and tenants' stores are open at once: each stays open
  once it has been asked for.
- Users and passwords of the server's own: it needs an identity provider,
  or a proxy, to be managed from another computer.
- A way for the desktop admin app to sign in through a proxy. (The one in a
  browser can.)
- Removing a record type or a field from a deployed schema.
- Deleting the data of a removed container, or of a removed or moved
  tenant: it is left where it was.
- A way to give the rows no one owns to a user, or to move a user's rows
  to another subject.
- Several server processes over one database telling each other's devices
  of changes ([Notifications](notifications.md#limits)).
- ODataSync's peer tokens.
