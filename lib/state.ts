import type { BbPluginApi } from "@get-bb/plugin-sdk";
import {
  activityOf,
  arrange,
  arrangeBy,
  classify,
  isSide,
  type Last,
  type Limits,
  type List,
  type Listed,
  listThreads,
  type Origin,
  orderThreads,
  sourceOf,
  standsAlone,
  type Thread,
  type ThreadStatus,
  titleOf,
  toThreads,
  UNNAMED,
} from "bb-plugin-quiet-sidebar/core";
import { automationTargets, type Target } from "bb-plugin-quiet-sidebar/automations";
import { type Extra, type Filled, filledOf, type Inside, isShown, type Mode, type ModelInfo, type MachineInfo, namedIn, type Origin as From, originOf, type ProjectInfo, type Tier, type Work, worksOf } from "bb-plugin-quiet-input/core";
import { Choices, type ListedCommand, type Speech } from "bb-plugin-quiet-input/server";
import { type Ask, askOf } from "./asks.ts";
import { type ChatItem, type PageBefore, toChatItems } from "./chat.ts";
import { linkMentions, mentionedThreads, type NameOf, plainMentions, type Tag, tagsIn } from "./mentions.ts";
import type { ChatPart } from "./parts.ts";
import { type Queued, toQueue } from "./queue.ts";
import { type PsstSettings, readersOf } from "./settings.ts";
import { Chosen } from "./tiers.ts";
import type { Update } from "./updates.ts";

export interface ThreadInfo extends Thread {
  projectName: string;
  /** The branch of the copy of the project it works in. Null: it works in the project itself. */
  worktree: string | null;
  /** The files it works in, where another thread can join it. Null: none yet, or none of its own. */
  files: { id: string; hostId: string; name: string | null; isCopy: boolean } | null;
  /** The thread above it hears nothing of it, so it speaks for itself. */
  unlinked: boolean;
  /** The thread it has come from: its parent, or the one it was forked from. */
  origin: From | null;
}
export interface Alert {
  id: number;
  threadId: string;
  title: string;
  kind: "done" | "failed" | "needs";
  summary: string;
}
export interface Snapshot {
  revision: number;
  settings: Omit<PsstSettings, "aliases" | "enabled" | "router">;
  /** The voice service of bb that reads the dictation; null: there is none. */
  voice: string | null;
  /** That service counts what it is asked. */
  sparing: boolean;
  /** Enter reaches an agent at work at once, as set in bb. False: the message waits for it. */
  steers: boolean;
  /** How much of their limits the accounts have spent. Empty: nobody knows. */
  limits: Limits[];
  /** A new version of Psst that bb can install; null: there is none. */
  update: Update | null;
  projects: ProjectInfo[];
  models: ModelInfo[];
  /** Where the agents can work, the machine of bb first. */
  machines: MachineInfo[];
  /** The speed chosen last for new threads, by provider. */
  tiers: Record<string, string>;
  /** What the plus offers beside files and the screen, by provider. */
  extras: Record<string, Extra[]>;
  threads: ThreadInfo[];
  /** The automations that go on in one of them. */
  automations: Target[];
  /** Them as the window shows them, and as it will show them the next time it opens. */
  list: List;
  fresh: List;
  alerts: Alert[];
}
export interface Chat {
  id: string;
  title: string;
  projectId: string;
  projectName: string;
  status: ThreadStatus;
  /** What the next turn runs on. */
  runs: Inside | null;
  /** What its agent may do by itself, and what it could be allowed to. */
  mode: Mode | null;
  modes: Mode[];
  /** How fast it is, and how fast it could be. `tiers`: null if nobody knows. */
  tier: string | null;
  tiers: Tier[] | null;
  /** The machine it works on. */
  hostId: string | null;
  /** How full the context of its agent is. Null: its provider has not said. */
  context: Filled | null;
  /** Its agent can go back to an earlier message. */
  editable: boolean;
  items: ChatItem[];
  /** Where the messages before these are. Null: these are all. */
  before: PageBefore | null;
  thinking: boolean;
  /** What goes on in it beside its agent, the oldest first. */
  background: Work[];
  /** The messages that wait for its agent, in the order they go. */
  queue: Queued[];
  asks: Ask[];
}
/** Messages further back. */
export type Page = Pick<Chat, "items" | "before">;

/** It is a matter of its own, and not only of the thread above it. */
export const isAlone = (thread: ThreadInfo) => standsAlone(thread) || thread.unlinked;

const CATALOG_TTL = 5 * 60 * 1000;

const snippet = (text: string | null | undefined) => {
  const flat = (text ?? "").replace(/[*_`#>]/g, "").replace(/\s+/g, " ").trim();
  return flat.length > 180 ? flat.slice(0, 179) + "…" : flat;
};

/** The beginning of a message, cut between words. */
export function shortTitle(text: string, most = 60) {
  const flat = text.replace(/\s+/g, " ").trim();
  if (flat.length <= most) return flat;
  const cut = flat.slice(0, most);
  return cut.slice(0, Math.max(cut.lastIndexOf(" "), most / 2)).trimEnd() + "…";
}

export class State {
  threads: ThreadInfo[] = [];
  /** The projects and the models. */
  readonly choices: Choices;
  alerts: Alert[] = [];
  automations: Target[] = [];
  lastError: string | null = null;
  readonly chosen: Chosen;
  /** The commands that the agent of a thread has named by itself. */
  private readonly told = new Map<string, readonly ListedCommand[]>();
  /** What a plugin is called that holds messages back. */
  private readonly plugins = new Map<string, string>();
  /** Of every thread seen so far, archived and hidden ones too. null: there is no such thread. */
  private readonly titles = new Map<string, string | null>();
  /** When something last happened in each of them. */
  private lasts = new Map<string, Last>();
  private catalogAt = 0;
  private alertId = Date.now();
  private debounce?: NodeJS.Timeout;
  private running: Promise<void> | null = null;
  private again = false;
  private readonly bb: BbPluginApi;
  private readonly changed: () => void;
  private readonly tellsAll: () => boolean;

  /** `tellsAll`: also threads that were not started in Psst raise alerts. */
  constructor(bb: BbPluginApi, changed: () => void, tellsAll = () => false) {
    this.bb = bb;
    this.changed = changed;
    this.tellsAll = tellsAll;
    this.chosen = new Chosen(bb);
    this.choices = new Choices(bb, changed);
  }

  listen() {
    const soon = () => this.schedule();
    const on = this.bb.events.on;
    on("thread.created", soon);
    on("thread.active", soon);
    on("thread.archived", soon);
    on("thread.unarchived", soon);
    on("thread.deleted", soon);
    on("experimental_thread.read", soon);
    // What goes on in the background may end, or be stopped, without waking the agent. While it works, its next pause tells.
    on("experimental_thread.events", ({ thread }) => {
      if (thread.status === "idle" || thread.status === "error") void this.lookBehind(thread.id).catch(() => {});
    });
    on("thread.idle", ({ thread, lastAssistantText }) => {
      this.alert(thread, "done", lastAssistantText);
      soon();
    });
    on("thread.failed", ({ thread, error }) => {
      this.alert(thread, "failed", error);
      soon();
    });
    on("interaction.pending", ({ thread }) => {
      this.alert(thread, "needs", "Needs your answer");
      soon();
    });
  }

  /** Reads the list again if a thread has something new in the background, or nothing any more. */
  private async lookBehind(threadId: string) {
    const listed = this.threads.find((thread) => thread.id === threadId);
    if (!listed) return;
    const { backgroundTasks } = await this.bb.sdk.threads.experimental_backgroundTasks.list({ threadId });
    if (backgroundTasks.length > 0 !== listed.background) this.schedule();
  }

  schedule(delay = 200) {
    clearTimeout(this.debounce);
    this.debounce = setTimeout(() => void this.refresh(), delay);
  }
  stop() {
    clearTimeout(this.debounce);
  }

  /**
   * Alerts drop out of the notch, so only threads started from Psst raise them, unless the user wants to hear of all. The
   * helpers of an agent report to it, and matter only when they are stuck. An archived one still ends its turn.
   */
  private alert(
    thread: Origin & Pick<Listed, "id" | "title" | "titleFallback" | "archivedAt" | "parentThreadId" | "parentNotifications">,
    kind: Alert["kind"],
    summary: string | null,
  ) {
    const side = isSide(thread);
    const ours = thread.originPluginId === this.bb.pluginId || (this.tellsAll() && (thread.parentThreadId === null || thread.parentNotifications === "off" || kind === "needs"));
    if (!ours || (thread.visibility !== "visible" && !side) || thread.archivedAt !== null) return;
    this.alerts = [
      ...this.alerts.slice(-9),
      { id: ++this.alertId, threadId: thread.id, title: titleOf(thread), kind, summary: snippet(plainMentions(summary ?? "", this.nameOf)) },
    ];
  }

  private readonly nameOf: NameOf = (kind, id) => {
    const name = kind === "thread" ? this.titles.get(id) : this.choices.projects.find((project) => project.id === id)?.name;
    return !name ? null : name.length > 60 ? name.slice(0, 59).trimEnd() + "…" : name;
  };

  /** The threads and projects tagged in a message the user sends. */
  tags(text: string): Tag[] {
    return tagsIn(text, (kind, id) => {
      const label = kind === "thread" ? this.titles.get(id) : this.choices.projects.find((project) => project.id === id)?.name;
      if (!label) return null;
      if (kind === "project") return { kind, projectId: id, label };
      const projectId = this.threads.find((thread) => thread.id === id)?.projectId;
      return { kind, threadId: id, ...(projectId ? { projectId } : {}), label };
    });
  }

  /** What the lists of commands and files need to know. */
  readonly known = {
    actionsOf: (providerId: string) => this.choices.actionsOf(providerId),
    isPersonal: (projectId: string) => this.choices.isPersonal(projectId),
    hostOf: (providerId: string, model?: string) => this.choices.hostOf(providerId, model),
    toldIn: (threadId: string) => this.told.get(threadId) ?? [],
  };

  /** Asks bb for the titles of threads that are in no list. */
  private async learn(ids: string[]) {
    const unknown = new Set(ids.filter((id) => !this.titles.has(id)));
    await Promise.all(
      [...unknown].map(async (threadId) => {
        try {
          this.titles.set(threadId, titleOf(await this.bb.sdk.threads.get({ threadId })));
        } catch (error) {
          if ((error as { status?: number }).status === 404) this.titles.set(threadId, null);
        }
      }),
    );
  }

  /** Puts names in place of the threads and projects the messages point at, and in front of what other threads have written. */
  async nameThreads(items: Pick<ChatItem, "parts" | "from">[]) {
    const texts = items.flatMap((item) => item.parts).filter((part) => part.kind === "text");
    const senders = items.flatMap(({ from }) => (from?.threadId ? [from] : []));
    await this.learn([...texts.flatMap(({ text }) => mentionedThreads(text)), ...senders.map(({ threadId }) => threadId!)]);
    for (const part of texts) part.text = linkMentions(part.text, this.nameOf);
    for (const sender of senders) {
      const title = this.titles.get(sender.threadId!);
      // It has been deleted since.
      if (title === null) sender.threadId = null;
      sender.title = title || sender.title || "Another thread";
    }
  }

  /** Resolves once the projects and models are as they are now. */
  async reload() {
    this.catalogAt = 0;
    await this.running;
    await this.refresh();
  }

  refresh(forceCatalog = false): Promise<void> {
    if (this.running) {
      this.again = true;
      return this.running;
    }
    this.running = (async () => {
      try {
        if (forceCatalog || Date.now() - this.catalogAt > CATALOG_TTL) await this.loadChoices();
        await this.loadThreads();
        this.lastError = null;
      } catch (error) {
        this.lastError = error instanceof Error ? error.message : String(error);
        this.bb.log.warn("refresh failed: " + this.lastError);
      } finally {
        this.running = null;
        this.changed();
        if (this.again) {
          this.again = false;
          this.schedule();
        }
      }
    })();
    return this.running;
  }

  /** bb has no news for them. */
  async refreshAutomations() {
    const next = await automationTargets(this.bb);
    if (JSON.stringify(next) === JSON.stringify(this.automations)) return;
    this.automations = next;
    this.changed();
  }

  private async loadChoices() {
    await this.choices.load();
    this.catalogAt = this.choices.complete ? Date.now() : 0;
  }
  private async loadThreads() {
    const rows = await listThreads(this.bb);
    // A project made in bb since the last look.
    if (rows.some((row) => !this.choices.projects.some((project) => project.id === row.projectId))) await this.loadChoices();
    for (const row of rows) this.titles.set(row.id, titleOf(row));
    const names = new Map(this.choices.projects.map((project) => [project.id, project.name]));
    const all = new Map(rows.map((row) => [row.id, row]));
    this.lasts = new Map(rows.map((row) => [row.id, activityOf(row, this.lasts.get(row.id))]));
    const filesOf = ({ environmentId: id, environmentHostId: hostId, environmentName, environmentBranchName, environmentIsWorktree }: Listed) =>
      id && hostId ? { id, hostId, name: environmentName ?? environmentBranchName ?? null, isCopy: environmentIsWorktree === true } : null;
    const cameFrom = (id: string) => {
      const [row, from] = [all.get(id)!, originOf(all.get(id)!)], other = from && all.get(from.id);
      return other && isShown(from, row, other) ? from : null;
    };
    this.threads = orderThreads(
      toThreads(rows.map(sourceOf)).map((thread) => {
        const row = all.get(thread.id)!;
        return {
          ...thread,
          updatedAt: this.lasts.get(thread.id)!.at,
          projectName: names.get(thread.projectId) ?? "",
          worktree: row.environmentIsWorktree ? (row.environmentBranchName ?? "worktree") : null,
          files: filesOf(row),
          unlinked: thread.parentId !== null && row.parentNotifications === "off",
          origin: cameFrom(thread.id),
        };
      }),
    );
  }

  // MARK: Side chats

  /** Starts a side chat: a fork that knows what was said in the thread so far, and that goes when the thread goes. */
  async openSide(threadId: string) {
    const { threads } = this.bb.sdk;
    const fork = await threads.fork({ sourceThreadId: threadId, lifecycleOwnerThreadId: threadId, visibility: "hidden" });
    this.schedule(0);
    return { threadId: fork.id };
  }

  /** Puts a side chat of our own away if nothing was ever said in it. */
  async dropSide(threadId: string) {
    const { threads } = this.bb.sdk;
    const thread = await threads.get({ threadId });
    if (thread.originPluginId !== this.bb.pluginId || !isSide(thread) || thread.archivedAt !== null) return;
    const [timeline, queued] = await Promise.all([threads.timeline({ threadId, deferContent: true }), threads.queuedMessages.list({ threadId })]);
    if (!("rows" in timeline) || timeline.rows.some((row) => row.kind !== "system") || queued.length > 0) return;
    await threads.archive({ threadId });
    this.schedule(0);
  }

  /** bb names no hidden thread, so the first words said in a side chat do. */
  async nameSide(threadId: string, text: string) {
    const listed = this.threads.find((thread) => thread.id === threadId);
    if (listed && (!listed.side || listed.title !== UNNAMED)) return;
    const title = shortTitle(plainMentions(text, this.nameOf));
    const thread = await this.bb.sdk.threads.get({ threadId });
    if (!title || thread.title || !isSide(thread)) return;
    await this.bb.sdk.threads.update({ threadId, title });
    this.schedule(0);
  }

  /** `order`: of the list on screen, which has to stay as it is. Null: it may follow what happens. */
  snapshot(revision: number, settings: PsstSettings, { service, sparing }: Pick<Speech, "service" | "sparing">, limits: Limits[], update: Update | null = null, order: string[] | null = null): Snapshot {
    const { aliases: _aliases, enabled: _enabled, router: _router, ...visible } = settings;
    const fresh = arrangeBy(settings.sortOrder === "stable" ? "stable" : "recent", this.threads, settings.groupByProject);
    return {
      revision,
      settings: { ...visible, smartReading: readersOf(settings) !== "" },
      voice: service,
      sparing,
      steers: this.choices.steers,
      limits,
      update,
      projects: this.choices.projects,
      models: this.choices.offered,
      machines: this.choices.machines,
      tiers: this.chosen.all,
      extras: this.choices.extras,
      threads: this.threads,
      automations: this.automations,
      list: order ? arrange(this.threads, settings.groupByProject, order) : fresh,
      fresh,
      alerts: this.alerts,
    };
  }

  async chat(threadId: string): Promise<Chat> {
    const { threads } = this.bb.sdk;
    const [thread, timeline, pending, options, waiting] = await Promise.all([
      threads.get({ threadId, include: "environment" }),
      // What came out of each step is read when it is opened.
      threads.timeline({ threadId, deferContent: true }),
      threads.interactions.list({ threadId }),
      threads.defaultExecutionOptions({ threadId }).catch(() => null),
      threads.queuedMessages.list({ threadId }),
    ]);
    const cards = pending.filter((row) => row.status === "pending");
    const said = "rows" in timeline ? timeline.rows : [];
    const side = isSide(thread);
    const state = classify({ ...thread, hasPendingInteraction: cards.length > 0 });
    // A new side chat takes a second to be made. Nobody has asked it anything yet.
    const status = side && state === "running" && said.every((row) => row.kind === "system") ? "idle" : state;
    const items = toChatItems(said, status === "running" ? "running" : "idle");
    await this.nameThreads(items);
    const named = namedIn(waiting);
    await Promise.all([this.learn([...mentionedThreads(named.text), ...named.threads]), this.namePlugins(named.plugins)]);
    if ("providerCommands" in timeline && timeline.providerCommands) this.told.set(threadId, timeline.providerCommands);
    const usage = ("contextWindowUsage" in timeline && timeline.contextWindowUsage) || null;
    const host = ("environment" in thread && thread.environment?.hostId) || null;
    return {
      id: thread.id,
      title: titleOf(thread),
      projectId: thread.projectId,
      projectName: this.choices.projects.find((project) => project.id === thread.projectId)?.name ?? "",
      status,
      runs: options && { providerId: thread.providerId, model: options.model, effort: options.reasoningLevel ?? null },
      mode: options?.permissionMode ?? null,
      modes: this.choices.modesOn(host, thread.providerId),
      tier: options?.serviceTier ?? null,
      tiers: this.choices.tiersOn(host, thread.providerId, options?.model),
      hostId: host,
      context: usage && filledOf({ used: usage.usedTokens, size: usage.modelContextWindow }),
      editable: thread.canEditMessages,
      items,
      before: "timelinePage" in timeline ? timeline.timelinePage.olderCursor : null,
      thinking: "activeThinking" in timeline && timeline.activeThinking != null,
      background: worksOf(timeline),
      queue: toQueue(waiting, { nameOf: this.nameOf, pluginName: (id) => this.plugins.get(id) ?? id, display: thread.runtime?.displayStatus, asking: cards.length > 0 }),
      asks: cards.map(askOf),
    };
  }

  private async namePlugins(ids: string[]) {
    if (ids.every((id) => this.plugins.has(id))) return;
    const { plugins } = await this.bb.sdk.plugins.list().catch(() => ({ plugins: [] }));
    for (const { id, name } of plugins) this.plugins.set(id, name || id);
  }

  /** The page before the one that ends at `before`. */
  async history(threadId: string, before: PageBefore): Promise<Page> {
    const page = await this.bb.sdk.threads.timeline({ threadId, deferContent: true, beforeAnchorSeq: before.anchorSeq, beforeAnchorId: before.anchorId });
    if (!("rows" in page)) return { items: [], before: null };
    const items = toChatItems(page.rows, "over");
    await this.nameThreads(items);
    return { items, before: page.timelinePage.olderCursor };
  }
}
