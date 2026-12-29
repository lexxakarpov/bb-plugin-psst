# Development

Nothing that moves is laid out by SwiftUI. The chats are drawn with Core Text (`native/Sources/Psst/Words.swift`, `Blocks.swift`,
`Page.swift`), and Core Animation moves the layers (`Stage.swift`, `Board.swift`, `Clock.swift`). Where text has to be broken
anew while the window changes its width, that happens once a frame, for the lines in sight only. SwiftUI draws what stands
still: the list, the field, the menus and the cards with questions.

The list of threads is only drawn here. Its order, the states of the threads, the limits, the sizes and the timing come from
`core/` in [Quiet Sidebar](https://github.com/lexxakarpov/bb-quiet-sidebar). `npm run look` writes the sizes into
`native/Sources/Psst/Look.swift`; run it after a change in `core/look.ts` there.

```sh
npm run typecheck
npm test
npm run check:native
node tests/router-eval.mjs claude-code claude-sonnet-5-6 low   # 124 phrases on a real model, about a minute
bb plugin build . && bb plugin reload psst                     # after a change in app.tsx
```
