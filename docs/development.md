# Development

Nothing that moves is laid out by SwiftUI. The chats are drawn with Core Text (`native/Sources/Psst/Words.swift`, `Blocks.swift`,
`Page.swift`), and Core Animation moves the layers (`Stage.swift`, `Board.swift`, `Clock.swift`). Where text has to be broken
anew while the window changes its width, that happens once a frame, for the lines in sight only. SwiftUI draws what stands
still: the list, the field, the settings, the menus and the cards with questions.

The list of threads is only drawn here. Its order, the states of the threads, the limits, the sizes and the timing come from
`core/` in [Quiet Sidebar](https://github.com/lexxakarpov/bb-plugin-quiet-sidebar). `npm run look` writes the sizes into
`native/Sources/Psst/Look.swift`; run it after a change in `core/look.ts` there.

The field is shared in the same way with the plugin Quiet Input, which draws it in bb itself. Its `core/` knows what goes on
beside an agent and what has come of its work, how fast and how free it may be, how full its context is, and has the colours,
sizes, signs and words for all of that. `npm run look` writes them into `native/Sources/Psst/Field.swift` and
`native/Sources/PsstCore/Said.swift`. What the field needs of bb is in its `server/`: the projects and models one can choose,
the reading of the words, the voice service, and new projects. Whatever is to change in both places is changed there, with its
tests. Psst uses the released tags of both plugins.

What has changed in a project, and its pull request, bb's own plugins for Git and GitHub know. Their calls are not promised to
anybody, so `lib/results.ts` shows only what it finds in their answers, and asks nobody while both settings are off.

To work on all of them at once, put them side by side and link them in `node_modules`.

## A Mac that the server is not on

`lib/macs.ts` looks every ten seconds which Macs are connected to bb, and keeps which of them the user wants Psst on (`macs` in
the storage of the plugin; `{ on: null }` as long as nobody has said). While that is open, `ask` in its news has the Macs to
choose from, and `app.tsx` asks. Up to 0.2.1 Psst was on every Mac and asked nobody. After an update from there everything
stays where it was: the old version has left a trace in the storage, and Psst was not installed just now. The trace alone says
little, since bb keeps the storage of a plugin that is removed.

On the Mac of the server, `lib/keeper.ts` builds and starts the app, and the app talks to the routes in `lib/http.ts`. On any
other Mac `host.ts` runs, a worker that bb starts there. It gets the Swift sources from the server, uses the same keeper, and
opens a door on 127.0.0.1 with the same routes (`lib/bridge.ts`). Every request goes through bb's own connection to the server as
a signal, and the answer comes back as a call, both in pieces of 4 MB (`lib/far-contract.ts`). So the app does not know where the
server is, and the server learns from two headers which Mac asks.

If the worker does not hear the server for forty seconds, it ends the event stream, and the app says that there is no connection.
After half an hour without a word it ends the app.

## Checks

```sh
npm run typecheck
npm test
npm run check:native
bb plugin build . && bb plugin reload psst   # after a change in app.tsx
```

`npm run check:native` also compiles the app without the compiler plugins that only Xcode has, since most people build it with the
Command Line Tools alone. From the SDK of macOS 27 on, `@State` needs such a plugin: write `@Kept` instead (`Kept.swift`).

How well a model reads the words is measured in Quiet Input, in `tests/router-eval.mjs`.

## Releasing

A release is a tag `vX.Y.Z` on `main`, and nothing else has to be uploaded. bb's marketplace reads the newest tag about every half
hour, and every bb that has Psst looks for one every six hours. bb offers it (`lib/updates.ts` puts that into the window) and
installs it when the user says so.

1. Set the new version in `package.json` and `package-lock.json` (`npm version X.Y.Z --no-git-tag-version`), and tell in
   `CHANGELOG.md` what is new for the user. A fix is the last number, something new the middle one.
2. Is something new in the core of Quiet Sidebar or of Quiet Input? Then release that first, and take its new tag into
   `dependencies`. A folder (`file:`) must not be in there: nobody else has it.
3. Run the checks above and `bb plugin publish --check`, and commit. Then `npm run check:install`: it builds that commit as bb does when
   somebody installs it, without the packages that only a developer has. `app.tsx` may take nothing but types from `@get-bb/plugin-sdk`.
4. `git tag vX.Y.Z && git push origin main vX.Y.Z`

- **A tag never moves.** A mistake is mended with the next version. bb keeps the version before, and goes back to it by itself if the
  new one does not start.
- **Which releases reach whom:** from the marketplace every newer one. Installed from the address of the repository, bb by itself
  stays within `^0.1.0`, so from 0.1 to 0.2 it only gives a hint. Psst's own window offers such a release as well.
- **Settings may only grow.** bb keeps those of the user, so a new one needs a default, and an old one keeps its meaning.
- **A newer bb** goes into `engines.bb` in `package.json`. Whoever has an older one stays on the last version that fits.
- **The app is built anew on every Mac** only if something in `native/` has changed.
