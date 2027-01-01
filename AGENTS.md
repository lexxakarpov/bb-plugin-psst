# psst

## Commits and releases

- Check every finished piece of work and commit it on its own at once. Add only your own files or hunks, and look at the
  staged diff first. Never commit, revert or stash the changes of others.
- No personal data in the repository: no names of real projects or threads, databases, archives, environment files, keys or
  logs. Test data is made up. No secrets in reports. Push checked commits to your origin before installing them. No force
  pushes, and no copying of files into an installed plugin.
- Everything in the repository is in English. Other languages appear only where a test or a prompt is about them.
- macOS only. Run `npm run typecheck`, `npm test` and `npm run check:native`. After a change in the core of Quiet Sidebar or Quiet Input,
  bring its version here up to date.
- To release, follow “Releasing” in `docs/development.md`. The installed Psst takes a release with `bb plugin update psst`. Never
  remove it or install it from this folder: that costs its certificate and with it every permission macOS gave to the app.
