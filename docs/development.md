# Development

Nothing that moves is laid out by SwiftUI. The chats are drawn with Core Text (`native/Sources/Psst/Words.swift`, `Blocks.swift`,
`Page.swift`), and Core Animation moves the layers (`Stage.swift`, `Board.swift`, `Clock.swift`). Where text has to be broken
anew while the window changes its width, that happens once a frame, for the lines in sight only. SwiftUI draws what stands
still: the list, the field, the menus and the cards with questions.

The list of threads is only drawn here. Its order, the states of the threads, the limits, the sizes and the timing come from
`core/` in [Quiet Sidebar](https://github.com/lexxakarpov/bb-quiet-sidebar). `npm run look` writes the sizes into
`native/Sources/Psst/Look.swift`; run it after a change in `core/look.ts` there.

## A Mac that the server is not on

`lib/macs.ts` looks every ten seconds which Macs are connected to bb. On the one of the server, `NativeService` builds and starts
the app, and the app talks to the routes in `lib/http.ts`. On any other Mac `host.ts` runs, a worker that bb starts there. It gets
the Swift sources from the server, uses the same `NativeService`, and opens a door on 127.0.0.1 with the same routes
(`lib/bridge.ts`). Every request goes through bb's own connection to the server as a signal, and the answer comes back as a call,
both in pieces of 4 MB (`lib/far-contract.ts`). So the app does not know where the server is, and the server learns from two
headers which Mac asks.

If the worker does not hear the server for forty seconds, it ends the event stream, and the app says that there is no connection.
After half an hour without a word it ends the app.

## Checks

```sh
npm run typecheck
npm test
npm run check:native
node tests/router-eval.mjs claude-code claude-sonnet-5-6 low   # 124 phrases on a real model, about a minute
bb plugin build . && bb plugin reload psst                     # after a change in app.tsx
```
