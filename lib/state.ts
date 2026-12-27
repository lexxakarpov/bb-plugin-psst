import type { BbPluginApi } from "@get-bb/plugin-sdk";
import { type Background, inBackground } from "./background.ts";
import { type ChatItem, type PageBefore, toChatItems } from "./chat.ts";
import { normalizeInteraction, type PsstInteraction } from "./interactions.ts";
import type { Limits } from "./limits.ts";
import { linkMentions, mentionedThreads, type NameOf, plainMentions, type Tag, tagsIn } from "./mentions.ts";
import type { ChatPart } from "./parts.ts";
import type { Catalog, Inside } from "./route-prompt.ts";
import { parseAliases, type PsstSettings } from "./settings.ts";

type Sdk = BbPluginApi["sdk"];
type Listed = Awaited<ReturnType<Sdk["threads"]["list"]>>[number];

export type ThreadStatus = "needs" | "failed" | "running" | "done" | "idle";
export interface ProjectInfo {
  id: string;
  name: string;
  personal: boolean;
  /** The machine its folder is on. */
  hostId: string | null;
  providerId: string | null;
  model: string | null;
  /** The effort last used there; bb's composer starts from it. */
  effort: string | null;
}
export interface ModelInfo {
  providerId: string;
  providerName: string;
  id: string;
  name: string;
  isDefault: boolean;
  efforts: string[];
  defaultEffort: string | null;
}
export interface ThreadInfo {
  id: string;
  title: string;
  projectId: string;
  projectName: string;
  status: ThreadStatus;
  updatedAt: number;
  /** The listed thread it stands below. */
  parentId: string | null;
  /** A side chat: it knows what was said in the thread above it, and says nothing there. */
  side: boolean;
  /** Something goes on in it beside its agent: a watcher, a long command, a helper. Its status says nothing of that. */
  background: boolean;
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
  /** What the accounts of the Account Pooler have spent. Empty: it is not in use. */
  limits: Limits[];
  projects: ProjectInfo[];
  models: ModelInfo[];
  threads: ThreadInfo[];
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
  items: ChatItem[];
  /** Where the messages before these are. Null: these are all. */
  before: PageBefore | null;
  thinking: boolean;
  /** What goes on in it beside its agent, the oldest first. */
  background: Background[];
  interactions: PsstInteraction[];
}
/** Messages further back. */
export type Page = Pick<Chat, "items" | "before">;

const DAY = 24 * 3600 * 1000;
const CATALOG_TTL = 5 * 60 * 1000;
const urgent: ThreadStatus[] = ["needs", "failed", "running", "done"];
const PAGE = 200;

type StatusRow = Pick<Listed, "status" | "hasPendingInteraction" | "latestAttentionAt" | "lastReadAt">;
export function classify(row: StatusRow, now = Date.now()): ThreadStatus {
  if (row.hasPendingInteraction) return "needs";
  if (row.status === "active" || row.status === "starting" || row.status === "stopping" || row.status === "pending") {
    return "running";
  }
  // Null: the user has marked it unread, and that does not wear off.
  const unread = row.lastReadAt === null || (row.latestAttentionAt > row.lastReadAt && now - row.latestAttentionAt < DAY);
  if (row.status === "error" && unread) return "failed";
  if (row.status === "idle" && unread) return "done";
  return "idle";
}

/**
 * Threads that want something come first; the rest stay in the order of their last activity. What belongs to a thread
 * follows it at once, and a thread is as pressing as the most pressing one below it.
 */
export function orderThreads(threads: ThreadInfo[]) {
  const listed = new Set(threads.map(({ id }) => id));
  const below = new Map<string | null, ThreadInfo[]>();
  for (const thread of threads) {
    const parentId = thread.parentId !== null && listed.has(thread.parentId) ? thread.parentId : null;
    below.set(parentId, [...(below.get(parentId) ?? []), thread]);
  }
  const families = (parentId: string | null): { rank: number; at: number; rows: ThreadInfo[] }[] =>
    (below.get(parentId) ?? [])
      .map((thread) => {
        const inside = families(thread.id);
        const own = urgent.includes(thread.status) ? urgent.indexOf(thread.status) : urgent.length;
        return {
          rank: Math.min(own, ...inside.map(({ rank }) => rank)),
          at: Math.max(thread.updatedAt, ...inside.map(({ at }) => at)),
          rows: [thread, ...inside.flatMap(({ rows }) => rows)],
        };
      })
      .sort((a, b) => a.rank - b.rank || b.at - a.at);
  return families(null).flatMap(({ rows }) => rows);
}

/** Whether a thread speaks for itself. The helpers of an agent report to it, and matter only when they are stuck. */
export const standsAlone = ({ parentId, side, status }: Pick<ThreadInfo, "parentId" | "side" | "status">) => parentId === null || side || status === "needs";

type Origin = Pick<Listed, "originKind" | "originPluginId" | "visibility" | "sourceThreadId">;
/** bb's own side chats are hidden forks made by this plugin. */
const SIDE_CHAT = "side-chat";
/** What a side chat is called until something is said in it. */
export const UNNAMED = "Side chat";
export const isSideChat = (row: Origin, pluginId: string) =>
  row.originKind === "fork" && row.visibility === "hidden" && row.sourceThreadId !== null && [pluginId, SIDE_CHAT].includes(row.originPluginId ?? "");

const busyBehind = ({ activity }: Pick<Listed, "activity">) =>
  activity.activeBackgroundCommandCount + activity.activeBackgroundAgentCount + activity.activeWorkflowCount > 0;

const titleOf = (row: Pick<Listed, "title" | "titleFallback">, side = false) =>
  (row.title || row.titleFallback || (side ? UNNAMED : "Untitled")).replace(/\s+/g, " ").slice(0, 160);
const snippet = (text: string | null | undefined) => {
  const flat = (text ?? "").replace(/[*_`#>]/g, "").replace(/\s+/g, " ").trim();
  return flat.length > 180 ? flat.slice(0, 179) + "…" : flat;
};

/** Forked and never spoken to: bb is done with it within seconds. */
const untouched = (row: Pick<Listed, "createdAt" | "updatedAt">) => row.updatedAt - row.createdAt < 10_000;

/** The beginning of a message, cut between words. */
export function shortTitle(text: string, most = 60) {
  const flat = text.replace(/\s+/g, " ").trim();
  if (flat.length <= most) return flat;
  const cut = flat.slice(0, most);
  return cut.slice(0, Math.max(cut.lastIndexOf(" "), most / 2)).trimEnd() + "…";
}

export class State {
  threads: ThreadInfo[] = [];
  projects: ProjectInfo[] = [];
  models: ModelInfo[] = [];
  alerts: Alert[] = [];
  lastError: string | null = null;
  /** Every provider has told its models. Right after bb starts they may not be up yet. */
  complete = false;
  /** Of every thread seen so far, archived and hidden ones too. null: there is no such thread. */
  private readonly titles = new Map<string, string | null>();
  private catalogAt = 0;
  private alertId = Date.now();
  private debounce?: NodeJS.Timeout;
  private running: Promise<void> | null = null;
  private again = false;
  private readonly bb: BbPluginApi;
  private readonly changed: () => void;

  constructor(bb: BbPluginApi, changed: () => void) {
    this.bb = bb;
    this.changed = changed;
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

  /** Alerts drop out of the notch, so only threads started from Psst raise them. An archived one still ends its turn. */
  private alert(
    thread: Origin & Pick<Listed, "id" | "title" | "titleFallback" | "archivedAt">,
    kind: Alert["kind"],
    summary: string | null,
  ) {
    const side = isSideChat(thread, this.bb.pluginId);
    if (thread.originPluginId !== this.bb.pluginId || (thread.visibility !== "visible" && !side) || thread.archivedAt !== null) return;
    this.alerts = [
      ...this.alerts.slice(-9),
      { id: ++this.alertId, threadId: thread.id, title: titleOf(thread, side), kind, summary: snippet(plainMentions(summary ?? "", this.nameOf)) },
    ];
  }

  private readonly nameOf: NameOf = (kind, id) => {
    const name = kind === "thread" ? this.titles.get(id) : this.projects.find((project) => project.id === id)?.name;
    return !name ? null : name.length > 60 ? name.slice(0, 59).trimEnd() + "…" : name;
  };

  /** The threads and projects tagged in a message the user sends. */
  tags(text: string): Tag[] {
    return tagsIn(text, (kind, id) => {
      const label = kind === "thread" ? this.titles.get(id) : this.projects.find((project) => project.id === id)?.name;
      if (!label) return null;
      if (kind === "project") return { kind, projectId: id, label };
      const projectId = this.threads.find((thread) => thread.id === id)?.projectId;
      return { kind, threadId: id, ...(projectId ? { projectId } : {}), label };
    });
  }

  /** Puts names in place of the threads and projects the messages point at, and in front of what other threads have written. */
  async nameThreads(items: Pick<ChatItem, "parts" | "from">[]) {
    const texts = items.flatMap((item) => item.parts).filter((part) => part.kind === "text");
    const senders = items.flatMap(({ from }) => (from?.threadId ? [from] : []));
    const unknown = new Set([...texts.flatMap(({ text }) => mentionedThreads(text)), ...senders.map(({ threadId }) => threadId!)].filter((id) => !this.titles.has(id)));
    await Promise.all(
      [...unknown].map(async (threadId) => {
        try {
          this.titles.set(threadId, titleOf(await this.bb.sdk.threads.get({ threadId })));
        } catch (error) {
          if ((error as { status?: number }).status === 404) this.titles.set(threadId, null);
        }
      }),
    );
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
        if (forceCatalog || Date.now() - this.catalogAt > CATALOG_TTL) await this.loadCatalog();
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

  private async loadThreads() {
    const rows: Listed[] = [];
    for (let page: Listed[] | null = null; page === null || page.length === PAGE; rows.push(...page)) {
      page = (await this.bb.sdk.threads.list({ limit: PAGE, offset: rows.length, includeHidden: true })) as Listed[];
    }
    // A project made in bb since the last look.
    if (rows.some((row) => !this.projects.some((project) => project.id === row.projectId))) await this.loadCatalog();
    const side = (row: Listed) => isSideChat(row, this.bb.pluginId);
    for (const row of rows) this.titles.set(row.id, titleOf(row, side(row)));
    const names = new Map(this.projects.map((project) => [project.id, project.name]));
    const live = new Set(rows.filter((row) => row.archivedAt === null && (row.visibility === "visible" || side(row))).map(({ id }) => id));
    this.threads = orderThreads(
      rows
        // A side chat without its thread is of no use, and bb leaves those it was asked for by mistake empty.
        .filter((row) => live.has(row.id) && (!side(row) || (live.has(row.sourceThreadId!) && !(row.originPluginId === SIDE_CHAT && untouched(row)))))
        .map((row) => {
          const parentId = side(row) ? row.sourceThreadId : row.parentThreadId;
          return {
            id: row.id,
            title: titleOf(row, side(row)),
            projectId: row.projectId,
            projectName: names.get(row.projectId) ?? "",
            status: classify(row),
            updatedAt: row.updatedAt,
            parentId: parentId !== null && live.has(parentId) ? parentId : null,
            side: side(row),
            background: busyBehind(row),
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
    if (thread.originPluginId !== this.bb.pluginId || !isSideChat(thread, this.bb.pluginId) || thread.archivedAt !== null) return;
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
    if (!title || thread.title || !isSideChat(thread, this.bb.pluginId)) return;
    await this.bb.sdk.threads.update({ threadId, title });
    this.schedule(0);
  }

  private async loadCatalog() {
    const { projects, providers } = this.bb.sdk;
    const listed = await projects.list({ includePersonal: true });
    this.projects = await Promise.all(
      listed.map(async (project) => {
        const [execution, last] = await Promise.all([
          projects.newThreadExecution({ projectId: project.id }).catch(() => null),
          projects.defaultExecutionOptions({ projectId: project.id }).catch(() => null),
        ]);
        return {
          id: project.id,
          name: project.name,
          personal: project.kind === "personal",
          hostId: (project.sources.find((source) => source.isDefault) ?? project.sources[0])?.hostId ?? null,
          providerId: execution?.providerId ?? null,
          model: execution?.model ?? null,
          effort: last?.reasoningLevel ?? null,
        };
      }),
    );
    const available = (await providers.list()).filter((provider) => provider.available);
    const catalogs = await Promise.all(
      available.map(async (provider) => {
        const options = await this.bb.sdk.system
          .executionOptions({ providerId: provider.id, preferCached: true })
          .catch(() => null);
        if (!options?.models.length) return null;
        return options.models.map((model) => ({
          providerId: provider.id,
          providerName: provider.displayName,
          id: model.model,
          name: model.displayName,
          isDefault: model.isDefault,
          efforts: model.supportedReasoningEfforts.map((effort) => effort.reasoningEffort),
          defaultEffort: model.defaultReasoningEffort ?? null,
        }));
      }),
    );
    this.complete = available.length > 0 && !catalogs.includes(null);
    // A provider that is silent for a moment keeps the models it had.
    this.models = available.flatMap(({ id }, i) => catalogs[i] ?? this.models.filter((model) => model.providerId === id));
    this.catalogAt = this.complete ? Date.now() : 0;
  }

  snapshot(revision: number, settings: PsstSettings, voice: string | null, limits: Limits[]): Snapshot {
    const { aliases: _aliases, enabled: _enabled, router: _router, ...visible } = settings;
    return {
      revision,
      settings: visible,
      voice,
      limits,
      projects: this.projects,
      models: this.models,
      threads: this.threads,
      alerts: this.alerts,
    };
  }

  /** What the router may choose from. "Opus alias" entries only repeat a real version. */
  catalog(settings: PsstSettings): Catalog {
    const aliases = parseAliases(settings.aliases);
    return {
      projects: this.projects
        .filter((project) => !project.personal)
        .map((project) => ({
          id: project.id,
          name: project.name,
          aliases: aliases
            .filter((entry) => entry.project.toLowerCase() === project.name.toLowerCase())
            .map((entry) => entry.alias),
        })),
      models: this.models.filter((model) => !/ alias$/i.test(model.name)),
    };
  }

  async chat(threadId: string): Promise<Chat> {
    const { threads } = this.bb.sdk;
    const [thread, timeline, pending, options] = await Promise.all([
      threads.get({ threadId }),
      // What came out of each step is read when it is opened.
      threads.timeline({ threadId, deferContent: true }),
      threads.interactions.list({ threadId }),
      threads.defaultExecutionOptions({ threadId }).catch(() => null),
    ]);
    const cards = pending.filter((row) => row.status === "pending");
    const said = "rows" in timeline ? timeline.rows : [];
    const side = isSideChat(thread, this.bb.pluginId);
    const state = classify({ ...thread, hasPendingInteraction: cards.length > 0 });
    // A new side chat takes a second to be made. Nobody has asked it anything yet.
    const status = side && state === "running" && said.every((row) => row.kind === "system") ? "idle" : state;
    const items = toChatItems(said, status === "running" ? "running" : "idle");
    await this.nameThreads(items);
    return {
      id: thread.id,
      title: titleOf(thread, side),
      projectId: thread.projectId,
      projectName: this.projects.find((project) => project.id === thread.projectId)?.name ?? "",
      status,
      runs: options && { providerId: thread.providerId, model: options.model, effort: options.reasoningLevel ?? null },
      items,
      before: "timelinePage" in timeline ? timeline.timelinePage.olderCursor : null,
      thinking: "activeThinking" in timeline && timeline.activeThinking != null,
      background: inBackground(timeline),
      interactions: cards.map((row) => normalizeInteraction(row)),
    };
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
