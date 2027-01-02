# What is new

## 0.6.0

**New**

- **Signs in one tone** in place of the coloured dots, for a screen without colours or simply for more calm. A question mark waits for your
  answer, an exclamation mark has failed, a turning ring works, a bright dot is unread. Where nothing is needed from you, there is a small
  grey dot, and nothing else. Switch on “Monochrome icons” in the window's settings; without it the colours stay.
- They are everywhere a colour said something: in the list and beside what is folded, above a chat, in the field, in the notes, and beside the
  folded notch. The limits show their percent from 80 % on.
- The same signs as in [Quiet Sidebar](https://github.com/lexxakarpov/bb-plugin-quiet-sidebar) 0.3, which has them for bb itself, on the phone,
  too.

## 0.5.0

**The settings have a page of their own.** They had outgrown their menu.

**New**

- **Five parts:** the window, threads, words and voice, shortcuts, and Psst itself. Click one, or go through them with ← and →. The gear or
  **⌘,** opens the page, and Esc, **⌘W** or the cross lead back to the chat or the words that you left.
- **Each setting says what it is for**, right below its name. You no longer have to point at a small sign for it.
- **Nothing is covered any more.** The list stays beside the page, and you see there at once how it looks when you group or order your threads.
- **Shortcuts** are a part of the page: click one and press the new keys.
- **A new version** marks the part “Psst” with a dot, and the gear leads straight to it.

**Fixed**

- **Folding projects** moves every line as one piece. Numbers, colours and clocks no longer appear at their last place while the name is
  still on its way.
- **Switch the sidebar on or off** in the settings, and the window changes its size smoothly. It jumped before.

## 0.4.1

**New**

- **Enter sends at once**, if you want it so. It waits a second or two for the model that reads your words, so that a project you name last is
  still understood. Switch “Enter sends at once” on in the window's settings, and a task goes at that moment, to the project and the model
  that the window shows.
- **Smart reading** has a switch of its own. Off, nobody reads your words: you choose the project and the model by hand, and Enter has
  nothing to wait for. Spoken commands such as “send it” need it.

**Fixed**

- A field that you empty and fill again no longer shows the project of the words before for a moment.

## 0.4.0

The list of threads does more, and is calmer. Most of it comes from Quiet Sidebar 0.2 and Quiet Input 0.1.5, made to fit the notch.

**New**

- **A menu for every thread.** Right-click a thread in the list: pin it, open it beside the chat, copy its link, rename it, let bb find a new
  title, archive or delete it.
- **Your buttons, up to three.** Point at a thread for a side chat, the pin and the archive. Drag any line of the menu to one of the places
  at its foot, and it becomes a button, too. “Open in bb” is in the menu now.
- **Subthreads.** “New subthread” in the menu opens the field for a new task, with the project and the files of the thread above it. You
  choose whether that one hears how it ends.
- **Fold a project** with a click on its name, or all of them with “Collapse all”. What is folded keeps a dot for each of its colours. A new
  thread in a project begins with the + beside its name.
- **Long projects start with five threads.** “30 more” shows the rest.
- **Pins** have a sign and stay at the top of their project. Pin and unpin a thread with a click in the same place.
- **A clock** marks a thread with an automation: point at it for the next run, click it to open the automation in bb.
- **Where a task works.** “Join another worktree…” goes on in the files of another thread. With several machines in bb you choose one, in the
  same menu.

**Changed**

- **What is new comes first** in the list, also while the window is open. Nothing moves while the pointer is there. Do you want the rows to stay
  where they are, as before? Set “Order” to “Stable” in the window's settings.
- The models to choose from are those of the machine the task runs on.

## 0.3.2

**Changed**

- **A new task always begins a new thread.** Psst no longer guesses whether your words are a message for a thread you name. That one
  becomes a link, and the new agent looks at it or writes to it. To write to a thread yourself, say “open the mint thread”: the
  microphone goes on listening there.

**New**

- **“New thread”**, said in a chat, leads to the field for a new task, and the microphone goes on listening.

**Fixed**

- A thread tagged with “@” is always found. Psst could say “No thread is called …” about it.

## 0.3.1

**New**

- **Where a thread has come from** stands before its name: the parent thread, or the one it was forked from. A click opens it.
- **Changed files and the pull request** can have a button each in the field, as in Quiet Input. Switch them on in the settings of the
  window; both are off at first. A click on a file shows what is new in it beside the chat. The pull request says how it stands,
  opens on GitHub, and can be merged or marked as a draft or as ready.
- Where not all buttons have room, “…” holds the rest.

**Fixed**

- Psst can be built again on a Mac that has only the Command Line Tools for macOS 27, without Xcode.
- If the app cannot be built, the status says why, and the log begins with the errors of the compiler.

## 0.3.0

https://github.com/user-attachments/assets/01c9d62e-3afa-4124-9743-aab29df52f3c

More of bb is now in the notch. Browse skills, manage the queue and see what is running while you write.
Setup shows which Macs are connected and where Psst is running.

**New**

- **A Mac for Psst.** If bb has no Mac yet, Psst offers **Open Machines** after installation. Settings → Psst → Status
  shows the name of each connected Mac and a **Run** button where Psst is off.
- **The queue.** While the agent works, Enter sends your message right into its work and ⌘Enter lets it wait until the agent is
  done, or the other way round if you have set it so in bb. A small bubble in the field says how many wait, and opens them:
  send one now, edit it, delete it, or drag it to another place. You see why one waits or could not be sent, and everything is the
  same in bb.
- ⌘Enter in the empty field sends the first waiting message at once, and ↑ takes the last one back into the field. It does not go
  out while you change it.
- **Fast mode.** Where the provider and the model offer it, the list of models has a bolt for it at the top: for a new task, and for an open thread from its next message on. While it is on, “Fast” stands beside the effort.
  As in bb, the choice is kept for each provider, and a model without it goes back to the usual speed.
- **Context.** A small ring beside the model of an open thread shows how full the context of its agent is. It turns orange at 75 %
  and red at 90 %, as in bb. Point at it for the numbers, here or at the top of the list of models.
- **What runs beside an agent is in the field.** Child threads, other agents and commands in the background have a small sign each, with
  how many there are. The list behind it opens a thread, or stops one of the others. Nothing takes room above the field any more. If
  a child thread needs you, its sign has an orange dot.
- **A plus in the field** takes the place of the paperclip. It opens the same list as in bb: files, skills, a plan, a goal, an
  automation, a plugin. “Take a screenshot” is there, too, and only in the notch.
- **Hold Send** for the other way to send: into the queue, right into the work of the agent, or, for a new task, and open it in bb.
- **Commands and skills.** Type “/” in any field, and a list shows the skills and commands the agent has there, with a line about
  each: for a new task and in an open thread. “$” lists the skills alone. “/clear” and “/compact” go as soon as you choose them.
- **A project of a folder you already have.** “New project” takes a name, or “Choose a folder…” below it. A path in place of the
  name does the same.
- **Files and folders with “@”.** Beside threads and projects, “@” now finds the files and folders of the project. In the message
  stands only the name, the agent gets the whole path. In a sent message a click on the name opens the file.

**Fixed**

- Menus open from the button they belong to, and no longer fly in from the side.
- A click on a word or on the context ring in a menu no longer reaches the chat behind it, where it could open a message for editing.
- On macOS 27 the folded notch covered icons in the menu bar, and the signs macOS shows before them, such as the music that is
  playing. macOS no longer tells where they are. If Psst may record the screen, it now looks at a picture of the menu bar alone
  once a second; otherwise only the dot stands on the right. Accessibility is no longer needed there, and not asked for.
- A message with a command or a file in it that has a hyphen in its name, such as “/code-review”, can be edited again.

## 0.2.2

**Better**

- **With several Macs you choose which of them get Psst.** bb asks after the installation, the Mac you sit at is already ticked, and
  nothing is built before you answer. Until now it came to every Mac connected to bb. One you add later stays without Psst until
  you turn it on in Settings → Psst → Status.
- With a single Mac nothing changes, and after this update Psst stays on the Macs it is on.

## 0.2.1

**Fixed**

- Say “in the project Lantern”, and only “Lantern” becomes a chip. Before, it swallowed the words that lead to the name, too. The
  same goes for a model.

## 0.2.0

https://github.com/user-attachments/assets/fe6d0f09-1698-44d5-a8d5-85d781165e79

**New**

- **Send to a thread by voice.** “Send to the metrics thread: add the numbers for December, send it” starts no new thread, the
  message goes right there. Name a thread in a task or in a chat, and the agent gets a link to it.
- **If several threads fit, Psst asks.** Say a number or a project, click one, or press Enter. Nothing is sent until it is clear.
- **Permissions.** Below the effort in the list of models you see and choose what the agent may do by itself: Accept Edits,
  Approve for me or Full Access, with the logic of bb. A sign beside it says what each one means with the agent you chose.
- **A new thread from a project.** Click the name of a project in the list, and the field for a new task opens with it chosen.

**Better**

- Dictated words come softly, and hardly any of them changes afterwards. Before, the whole text was written anew with every
  answer of the voice service. They appear about half a second later for that.
- A project, a model or a thread you name becomes a chip right in the text.

**Fixed**

- The last word of a dictation, often “send it”, no longer gets lost after a long sentence.

## 0.1.11

- “Open settings” for the screen works again after Psst was removed and installed anew. It led to a list without Psst in it; now
  macOS asks first and puts it there.

## 0.1.10

A security release: please update. Each of the three gaps took a program or an agent that already runs on one of your Macs.

- `bb psst say` takes no picture of the screen anymore, whatever its text asks for. An agent or another program on your Mac could
  get one that way without a permission of its own. In the window everything stays as it was: the camera and “capture my screen”.
- The app is signed with the hardened runtime of macOS. Before, another program on your Mac could load its code into Psst, and
  use the microphone and the screen with the permissions you gave to Psst.
- With bb on several machines, the app on another Mac reaches only what Psst itself needs. Before, a program on that Mac could
  get through to all of bb on the server.

## 0.1.9

- The card in the store begins with a short moving picture: say a task, drop in a file, and open the page beside the chat. Its
  pictures are no longer cut at the sides, and a link leads to the film.

## 0.1.8

- Gemini can read your words, too. It comes after Sonnet and Luna, if bb has it: through Antigravity CLI with a Google account,
  or through Gemini CLI with an API key. The guide tells how to add it. The order is still yours to choose: “Models that read
  your words”.

## 0.1.7

- A new film and new pictures: capturing the screen, the pictures an agent looked at, and how the folded notch makes room for the
  menu bar.

## 0.1.6

- When icons cut the name in the folded notch short, the left side gets as short as the right one. Only the menus of an app
  make the two sides differ.

## 0.1.5

- When icons shorten the right side of the folded notch, the left side stays as it is. The dot stays with one more icon, too.

## 0.1.4

- The folded notch is equally wide on both sides. Where the menu bar has too little room, only that side gets shorter, while
  you watch. For the menus on the left that takes Accessibility: the gear → First steps.
- A pinch really enlarges a picture now. Psst had taken itself for the app in front and so never came there.

## 0.1.3

- The folded notch is smaller: the bb mark on the left, the thread and its dot on the right.
- It no longer covers the icons in the menu bar: the name gets only the room up to the first one. The mark makes way for the
  menus of an app, too, once you allow Accessibility: the gear → First steps.
- A pinch enlarges a picture again. macOS had kept giving it to the app behind Psst.

## 0.1.2

- The camera and the file beside the paperclip work again in a new task with the sidebar.
- The window stays open after you have allowed the microphone.
- “Turn Psst off” in the settings of the window.
- After Psst was removed and installed again, macOS asks for the screen anew. Before, the old entry in System Settings looked
  switched on and allowed nothing.
- At first the list is grouped by project, and notes come for all threads. What you have chosen yourself stays.
- A new icon.

## 0.1.1

- Enlarge a picture with a pinch on the trackpad or by scrolling, at the place you point at. Scroll sideways to move an
  enlarged picture, or to get to the next one.
- The repository is called `bb-plugin-psst` now. The old address leads there.

## 0.1.0

The first release.
