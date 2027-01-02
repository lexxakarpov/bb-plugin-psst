Press Option twice, over any app, and bb comes out of the notch of your Mac. Read what your agents wrote, answer, start the next task, and press Option twice again to be back where you were. [Watch the film](https://github.com/lexxakarpov/bb-plugin-psst#readme), it takes 55 seconds.

[What’s new](https://github.com/lexxakarpov/bb-plugin-psst/releases), with short films

## What you get

- **The notch.** It shows the thread you had open last, and its dot whether it works, is done or needs you. It takes only the room that the menu bar leaves. When a thread ends or needs an answer, a note drops out of it. On a screen without colours, signs in one tone take the place of the dots.
- **Threads and chats.** The list of all your threads, with projects that fold, pins and a menu on right click. Chats with pictures, pages and files, questions with their options, side chats, and up to four chats and files side by side.
- **In a thread.** Open **+** for skills, files and screenshots. Check context and Fast mode where available, see running commands, and edit or reorder queued replies.
- **New tasks.** Choose the project, the model and the effort, and where the thread works: in the project folder, in a new worktree, in the files of another thread or on another machine. Begin subthreads from the list. Drop files on the notch, or capture the screen.
- **Voice.** Hold the second press and speak in any language. A model finds the project, the model and commands such as “send it” in your words.

## Install

If the bb server runs on this Mac, just install Psst. If it runs elsewhere, check **Settings → Machines** first. If your Mac is missing, choose **Add a machine** and run the private command in Terminal on your Mac. This lets the server run tasks on your Mac. [Remote setup](https://github.com/lexxakarpov/bb-plugin-psst/blob/main/docs/guide.md#when-bb-runs-on-another-machine)

Psst starts automatically on the only eligible Mac. With several Macs, tick the ones you want and press **Install**. Already installed? Go to **Settings → Psst → Status** and press **Run** if your Mac says **Switched off**.

Psst is a small Mac app that is built on your Mac when you install the plugin. That takes one to three minutes, and bb tells you when it is ready. Then the window opens with the first steps. It asks for the microphone, for screen recording and, up to macOS 26, for Accessibility, which only tells it where the menus end, and it works without any of them.

## Requirements

- macOS 26 or later and bb 0.52 or later. It also works without a notch.
- Apple’s Command Line Tools with Swift 6.2 or later. If missing, run `xcode-select --install` on your Mac. The app and what the compiler keeps take about 330 MB.
- Dictation uses the voice service chosen in bb. Your words for a new task are read by a fast model through your own accounts in bb, which uses a little of their limits. “Smart reading” in the settings switches that off.
