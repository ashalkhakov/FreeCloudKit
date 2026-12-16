# FreeCloudKitAdmin in a browser

The admin app of a FreeCloudKit server, as `fcl-serve` serves it at its own
address: deploy an app's model to its container, hand containers to their
owners, manage tenants. Whoever runs the server and whoever has a container
on it use the same page; each sees what is theirs to manage. What it does
is in [the server guide](../../docs/server.md#the-admin-app).

![The containers of a server, and one of them](../../docs/images/admin-containers.png)

It is the desktop app ([Apps/Admin](../Admin)) translated to Objective-J,
to run on [Cappuccino](https://www.cappuccino.dev): a file for a file, with
`CP` for `NS`, the same classes and methods in the same order. Its data is
Core Data over the admin API, by
[FreeCoreData](https://github.com/ashalkhakov/FreeCoreData-Cappuccino) and
[ODataKit](https://github.com/ashalkhakov/ODataKit-Cappuccino) for
Cappuccino.

## Build and check

[docs/building.md](../../docs/building.md#the-admin-app-for-a-browser) has
the steps. In short, with the two beside this repository:

```sh
Apps/AdminWeb/build.sh                                                     # build/console
build/fcl-serve -StoreURL /tmp/cloud -ConsoleFolder build/console          # then open http://127.0.0.1:8080/
node Apps/AdminWeb/check.js build/fcl-serve build/Notes.momd build/fcltool # the app driven in a headless browser
```

`check.js` starts servers of its own, one with no sign-in and one with a
stand-in for an identity provider, and uses the page as a person does:
clicks, keys and files. It also compares the schema the page makes of a
model with `fcltool`'s.

## What differs from the desktop app

- **It has one server**, the one it came from, so there is no Connect
  panel to type an address in, no File → Close, no Quit and no updates to
  look for. The panel is there to sign in.
- **Signing in** is ODataKit's `ODataSignIn` in both. In a browser it is
  OpenID Connect's authorization code flow with PKCE, where the desktop app
  has the device flow: the browser goes to the provider's page and comes
  back. `FCASignIn` is what this page wants besides: the tokens are the
  tab's alone (`sessionStorage`), and signing out signs out at the provider
  too.
- **Nothing waits.** Where the desktop app asks the server and goes on with
  the answer, here the answer comes to a completion handler.
- **Files.** Choosing a model is the browser's own file panel, and a schema
  is saved as a download. A `.momd` is a folder, which a file panel does not
  choose: choose the current version's `.mom` in it, or a schema saved
  with `fcltool schema Notes.momd > Notes.json`. Models compiled by Apple's
  `momc` and by FreeCoreData's are both read here (`FCABinaryPropertyList`,
  `FCAModelFile`).
- **`FCLSchema`** is only the making and the reading of a schema. What can
  follow what is deployed is the server's to say.

The XIBs are made from the desktop's by `xibs.py`, and compiled by
`nib2cib` (`NIB2CIB=1 build.sh`); the compiled ones are in the repository,
so that a build needs no Mac.

Where Cappuccino 1.3.1 behaves otherwise than AppKit, the place is marked
`// CAPPUCCINO:` in the source, with what it does.
