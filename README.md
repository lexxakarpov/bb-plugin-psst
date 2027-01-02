# Psst

**[bb](https://getbb.app) in your Mac's notch.** Press Option twice, over any app: read your threads, answer an agent, start the
next task. Press it twice again, and you are back where you were.

https://github.com/user-attachments/assets/79f71b7b-565e-47ff-afa2-4f3096f727fb

- **It is always there.** The notch shows the thread you had open last, and its dot whether it works, is done or needs you.
- **It is all of bb you need in between.** Chats with pictures, pages and files, questions to answer, up to four side by side.
- **Type it or say it.** “In aurora, on Opus, build a landing page, send it.” In any language.

## Install

You need macOS 26 or later and bb 0.52 or later.

**On a Mac running its own bb server**, open **Plugins → Psst → Install**. Psst starts automatically on a single Mac.

**With a remote bb server**, check **Settings → Machines** in that bb first. If your Mac is missing, choose **Add a machine**
and run the private command in Terminal on your Mac. That lets the server run tasks on your Mac. Your projects can stay
where they are. Then install Psst in bb. [Step-by-step setup](docs/guide.md#when-bb-runs-on-another-machine)

With several Macs, tick the ones you want and press **Install**. Already installed Psst? Check **Settings → Psst → Status**
and press **Run** if your Mac says **Switched off**.

The first build takes one to three minutes. bb tells you when it’s ready and the window opens with the first steps.

<img src="screenshots/first-steps.jpg" alt="The first steps: the keys, the microphone, the screen, and the folder for new projects" width="720">

Building requires Apple’s Command Line Tools with Swift 6.2 or later. If bb says they’re missing, run `xcode-select --install`
in Terminal on your Mac. Psst resumes automatically.

**Three permissions, and all of them can wait.** Everything else works without any.

| macOS asks for | What it is for | Without it |
| --- | --- | --- |
| Microphone | dictation | you type; a click on the microphone says what is missing |
| Screen recording | the button that attaches a picture of your screen; on macOS 27 also a look at the menu bar alone, so that the folded notch covers no menus and icons | files and copied pictures still go along; on macOS 27 the folded notch stays short, without the name of the thread |
| Accessibility, up to macOS 26 | seeing where the menus of the app in front end, and nothing else | the folded notch stays short on the left, and its bb mark may cover the last menu of an app that has many |

After you allow the screen, macOS starts Psst again. The gear → **Psst** → **First steps** brings the page back at any time.

## The gestures

| | |
| --- | --- |
| **⌥⌥** | open the window, and fold it |
| **⌥⌥**, holding the second press | open it and talk |
| **⌥↓** and **⌥↑** | next and previous thread |
| **⌘N** | a new task |
| **Enter** | send |
| **Esc** | one step back |

Every one of them can be changed: the gear → **Shortcuts**. [All keys](docs/guide.md#keys)

## What you can do

### Start a task

<img src="screenshots/task.jpg" alt="A new task: the project and the model are found in the words, and a picture goes along" width="720">

Type or say what needs doing. Psst finds the project and the model in your words, or you choose them below the text. For a project
with Git you also choose where the thread works: in the **project folder**, right in your files, or in a **new worktree** on a branch
of its own. A new project takes one sentence, or a name.

Drop pictures and files on the notch, paste them, or capture the screen. **@** tags threads, projects and files, and **/** lists
the commands and skills of the agent.

### See what needs you

An amber dot waits for your answer, blue works, green is done, red failed. A light going round a dot means that something runs in
the background. The folded notch shows the same for the thread you are in, and when a task ends or needs an answer, a note
drops out of it.

Your screen has no colours, or you want it calmer? Switch on **Monochrome icons**, and signs in one tone take the place of the dots: a question
mark waits for your answer, an exclamation mark has failed, a turning ring works, a bright dot is unread. Where nothing is needed
from you, there is a small grey dot, and nothing else.

<img src="screenshots/monochrome.gif" alt="The same list of threads, first with coloured dots, then with signs in one tone" width="720">

<img src="screenshots/menu-bar.jpg" alt="The folded notch with the bb mark, the name of the thread and its dot; beside many menus and icons it is shorter" width="720">

It is never in the way: where the menus of an app or your icons come close, it gets shorter at once.

Not now? Hold the dot down, and the thread is unread again, to come back to later. Right-click a thread for all else: pin it, begin a
subthread, rename or archive it. Click the name of a project to fold it; its colours stay in sight.

### Answer without leaving your app

<img src="screenshots/question.jpg" alt="A question of an agent with its options in the chat" width="720">

Questions, requests for permission and for secrets stand in the chat, and one click answers them. You can go on with another model or
effort, edit a message you have sent, stop the agent, or open a side chat that knows the thread and says nothing in it.

### Keep things side by side

<img src="screenshots/two-chats.jpg" alt="Two chats beside each other: one is at work, the other shows a chart" width="860">

Drag a thread from the sidebar into the window: up to four chats and files share it. Charts and pages of an agent stand in the
chat as in bb. A link to a file opens the file right there, and it follows the changes an agent makes.

### See what it sees

<img src="screenshots/pictures.jpg" alt="A chat with the pictures that were sent, and the one the agent looked at unfolded" width="720">

The pictures you send and the ones an agent looked at stand in the chat. Click one, and the window grows around it; pinch to look
closer.

### Talk

Hold the second press of ⌥⌥ and speak. The words appear as you go, and a model finds the project, the model, threads and commands
in them. “Look at what the mint thread did” gives the new agent a link to it, and if two are called mint, Psst asks which one.
“Open the mint thread” goes there, and “new thread” leads from a chat to a new task.
“Send it” sends, a pause does not. Fold the window meanwhile and go on working: the notch shows your last words.

### Make it yours

<img src="screenshots/window.jpg" alt="The small window without the sidebar: the field, and the threads below it" width="720">

Keep the sidebar beside every chat, or turn it off, and the window is as small as this. Let it widen by itself for a second column, or
keep it narrow. Make the glass clearer or darker, and choose your own keys.

**[Everything in detail](docs/guide.md)**

## Settings

The gear in the window, or **⌘,**, opens a page with all you need day to day: the window, threads, words and voice, shortcuts, and Psst
itself. Below each setting stands what it is for. The page of the plugin in bb has the same settings in the same order, and a few more.

<img src="screenshots/settings.jpg" alt="The settings in the window" width="720">

| Setting | At first | |
| --- | --- | --- |
| Darkness | 5 | of the glass, from 0, clear, to 10, almost black |
| Lively eyes | on | the logo in the notch blinks, and looks around while threads work |
| Monochrome icons | off | signs in one tone in place of the coloured dots, for screens without colours |
| Sidebar | on | the list of threads at the left; without it, below the field |
| Widen for two columns | on | for as long as chats or files stand side by side |
| Side chats and files | below | the thread, or beside it |
| Changed files in the field | off | a button for what has changed in the project of a thread; a click on a file shows what is new in it |
| Pull request in the field | off | a button for the pull request of the branch: how it stands, GitHub, merging |
| Tell about all threads | on | a note drops out of the notch for every thread; off, only for those started in Psst |
| Group by project | on | in the list |
| Order | recent | what is new comes first; “Stable” keeps the threads in their places while the window is open |
| Mark as read after | 5 s | that a finished thread was open; bb itself marks it at once |
| Projects folder | `~/projects` | where a project you make in Psst gets its folder |
| Smart reading | on | a model finds the project, the model and commands in your words; off, and you choose by hand |
| Enter sends at once | off | a task does not wait until your words are read, and goes to the project and the model that the window shows |
| Send after a pause | off | sends a dictation without “send it” |
| Sounds | on | |
| Shortcuts | | all of them |
| *In bb:* New threads work in | the project folder | the same choice as beside the field |
| *In bb:* Buttons on a thread | side chat, pin, archive | easier in the window: right-click a thread, and drag a line of the menu to its foot |
| *In bb:* Models that read your words | Sonnet 5.6, then GPT-6 Luna, then Gemini | for smart reading: the first one you have; without any, the default model of a provider you have |
| *In bb:* Length of that pause | 2 s | |
| *In bb:* Other names of projects | | what you call them when you speak |

## If something is not as you expect

| | |
| --- | --- |
| **⌥⌥ opens another app, too** | Some assistants use the same keys. Change them there, or in Psst: the gear → Shortcuts. |
| **There is no notch on my Mac** | Psst hangs in its place at the middle of the top edge and works the same. With several screens it lives on the one with the notch, and opens on the one your pointer is on. |
| **Nothing is in the notch** | Check **Settings → Psst → Status**. If your Mac is missing, choose **Open Machines** and [connect it](docs/guide.md#when-bb-runs-on-another-machine). |
| **Psst is on the wrong Mac** | In **Settings → Psst → Status**, press **Run** beside the Mac you want and **Turn off** beside the other one. |
| **`bb plugin logs psst` gives `ECONNREFUSED 127.0.0.1:38886`** | The command tried a local server. If bb runs elsewhere, run the command in a terminal on that server. |
| **“No connection to bb”** | bb does not reach this Mac, or its server is off. Psst goes on by itself when it is back. |
| **There is no microphone, or it is crossed out** | bb turns speech into text, so voice has to be on in the settings of bb. If it is, macOS does not let Psst use the microphone; click it to change that. |
| **The words come in larger pieces** | bb cloud counts how often it is asked, so with it Psst asks less often. Other services answer two or three times a second. |
| **It takes the wrong project** | Add a line under “Other names of projects”: `my shop = webshop` |
| **A picture says “the file is gone”** | The agent looked at a file that no longer exists. Only Claude Code keeps a copy, on the machine it ran on. |
| **macOS asks for the permissions again** | The certificate that identifies Psst was deleted, with the data of the plugin. Allow them once more. |

## Where your data goes

- **Threads and messages** stay between Psst and your bb. If bb runs on another machine, they take the connection that bb has to
  your Mac anyway. Pictures and pages in a chat load what they link to, as in bb.
- **Your voice** goes to the voice service you chose in bb, and only while you dictate; macOS shows its orange dot then. Psst keeps the
  recording in memory until it is read. For sending, it is packed into a temporary file that is deleted at once.
- **What you dictate and what you type for a new task** is read by a fast model through your own accounts in bb, in a hidden thread,
  to find the project, the model, threads and commands. To find a thread it also gets the names of your threads. This uses a
  little of your limits.
- **The screen** is captured only when you ask for it in the window, and goes along with your message. `bb psst say` cannot do it,
  so no agent gets a picture of your screen that way.
- **Pictures an agent looked at** come from the log of Claude Code on the machine where the agent runs (`~/.claude/projects`), which
  Psst only reads.
- **The app** is signed with a certificate made on your Mac, in a keychain of its own. Your keychains are not touched, and nothing
  else trusts it. It runs with the hardened runtime of macOS, so no other program can load code into it.

It takes about 330 MB, nearly all of it what the compiler keeps for the next update.

## Updates

A small dot at the gear means that there is a new version: the gear leads to it, and there you press **Update**. bb installs it, Psst builds itself
anew, and in one to three minutes it is back in the notch, with your settings and permissions. If a version does not start, bb puts
the old one back. You can also run `bb plugin update psst` on the bb server. Nothing is installed without you.

## In the Terminal

Run these commands on the bb server or in a terminal connected to that bb.

```sh
bb plugin install psst               # if you prefer the command line
bb psst status                      # is it running, and if not, why
bb plugin logs psst                 # build errors
bb psst open|close|toggle|listen
bb psst say "text"                  # as if it had been dictated; --send sends it
bb psst route "text"                # which project, model or thread it selects
bb psst restart|rebuild|stop|start
bb plugin remove psst               # and it is gone
```

## More

- **The same list in bb itself:** [Quiet Sidebar](https://github.com/lexxakarpov/bb-plugin-quiet-sidebar), made as a part of Psst, is a plugin of its own.
- **How it is made:** [docs/development.md](docs/development.md).
- **Something is wrong or missing?** [Open an issue](https://github.com/lexxakarpov/bb-plugin-psst/issues), with what `bb psst status` says. And if Psst is of use to you, a star
  helps others find it.

The projects, threads and numbers in the pictures are made up. [MIT](LICENSE)
