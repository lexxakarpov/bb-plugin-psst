import { existsSync } from "node:fs";
import { join, posix } from "node:path";
import type { BbPluginApi } from "@get-bb/plugin-sdk";
import {
  arrange,
  classify,
  isSide,
  type Limits,
  type List,
  type Listed,
  listThreads,
  type Origin,
  orderThreads,
  sourceOf,
  type Thread,
  type ThreadStatus,
  titleOf,
  toThreads,
  UNNAMED,
} from "bb-plugin-quiet-sidebar/core";
import { type Ask, askOf } from "./asks.ts";
import { type Background, inBackground } from "./background.ts";
import { type ChatItem, type PageBefore, toChatItems } from "./chat.ts";
import type { Actions, Listed as Told } from "./hints.ts";
import { linkMentions, mentionedThreads, type NameOf, plainMentions, type Tag, tagsIn } from "./mentions.ts";
import { type Mode, modesOf } from "./mode.ts";
import type { ChatPart } from "./parts.ts";
import { namedIn, type Queued, toQueue } from "./queue.ts";
import type { Catalog, Inside } from "./route-prompt.ts";
import { parseAliases, type PsstSettings } from "./settings.ts";
import { Chosen, type Tier, tiersOf } from "./tiers.ts";
import type { Update } from "./updates.ts";
import type { Speech } from "./voice.ts";

export interface ProjectInfo {
  id: string;
  name: string;
  personal: boolean;
  /** The machine its folder is on. */
  hostId: string | null;
  /** Git keeps it, so a thread can work in a copy of its own. */
  repo: boolean;
  providerId: string | null;
  model: string | null;
  /** The effort and the permissions last used there; bb's composer starts from them. */
  effort: string | null;
  mode: Mode | null;
  /** The speed last used there, and with whom: another provider has its own. */
  speed: { providerId: string; tier: string } | null;
}
export interface ModelInfo {
  providerId: string;
  providerName: string;
  id: string;
  name: string;
  isDefault: boolean;
  efforts: string[];
  defaultEffort: string | null;
  /** Its agent tells the levels of a model only when asked about this very one. */
  untold: boolean;
  guarded: boolean;
  /** The machines that have it, the one of bb first. */
  hosts: string[];
  /** What its agent may be allowed to do on each of them. */
  modes: Record<string, Mode[]>;
  /** How fast it can be on each of them, beside the usual speed. */
  tiers: Record<string, Tier[]>;
}
export interface ThreadInfo extends Thread {
  projectName: string;
  /** The branch of the copy of the project it works in. Null: it works in the project itself. */
  worktree: string | null;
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
  /** The speed chosen last for new threads, by provider. */
  tiers: Record<string, string>;
  threads: ThreadInfo[];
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
  /** How many tokens its agent has in mind, and how many it can. Null: its provider has not said. */
  context: { used: number; size: number } | null;
  /** Its agent can go back to an earlier message. */
  editable: boolean;
  items: ChatItem[];
  /** Where the messages before these are. Null: these are all. */
  before: PageBefore | null;
  thinking: boolean;
  /** What goes on in it beside its agent, the oldest first. */
  background: Background[];
  /** The messages that wait for its agent, in the order they go. */
  queue: Queued[];
  asks: Ask[];
}
/** Messages further back. */
export type Page = Pick<Chat, "items" | "before">;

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

const speedOf = ({ providerId, serviceTier: tier }: { providerId: string; serviceTier: string }) => ({ providerId, tier });
/** Without a model: what its provider declares for all of them. */
const speedKey = (hostId: string | null, providerId: string, model = "") => [hostId, providerId, model].join(" ");

export class State {
  threads: ThreadInfo[] = [];
  projects: ProjectInfo[] = [];
  models: ModelInfo[] = [];
  alerts: Alert[] = [];
  lastError: string | null = null;
  /** Every provider has told its models. Right after bb starts they may not be up yet. */
  complete = false;
  /** A setting of bb, see `Snapshot`. */
  steers = true;
  /** bb allows more than the usual speed. */
  private fast = true;
  /** The speeds of each model on each machine, those too that bb offers only where they are in use already. */
  private speeds = new Map<string, Tier[]>();
  readonly chosen: Chosen;
  /** What bb's field offers with each provider, and what the agent of a thread has named by itself. */
  private readonly actions = new Map<string, Actions>();
  private readonly told = new Map<string, readonly Told[]>();
  /** What a plugin is called that holds messages back. */
  private readonly plugins = new Map<string, string>();
  /** Of every thread seen so far, archived and hidden ones too. null: there is no such thread. */
  private readonly titles = new Map<string, string | null>();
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
    thread: Origin & Pick<Listed, "id" | "title" | "titleFallback" | "archivedAt" | "parentThreadId">,
    kind: Alert["kind"],
    summary: string | null,
  ) {
    const side = isSide(thread);
    const ours = thread.originPluginId === this.bb.pluginId || (this.tellsAll() && (thread.parentThreadId === null || kind === "needs"));
    if (!ours || (thread.visibility !== "visible" && !side) || thread.archivedAt !== null) return;
    this.alerts = [
      ...this.alerts.slice(-9),
      { id: ++this.alertId, threadId: thread.id, title: titleOf(thread), kind, summary: snippet(plainMentions(summary ?? "", this.nameOf)) },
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

  /** What the lists of commands and files need to know. */
  readonly known = {
    actionsOf: (providerId: string) => this.actions.get(providerId) ?? [],
    isPersonal: (projectId: string) => this.projects.some(({ id, personal }) => id === projectId && personal),
    hostOf: (providerId: string, model?: string) => this.models.find((one) => one.providerId === providerId && (!model || one.id === model))?.hosts[0],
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
    const rows = await listThreads(this.bb);
    // A project made in bb since the last look.
    if (rows.some((row) => !this.projects.some((project) => project.id === row.projectId))) await this.loadCatalog();
    for (const row of rows) this.titles.set(row.id, titleOf(row));
    const names = new Map(this.projects.map((project) => [project.id, project.name]));
    const copies = new Map(rows.flatMap((row) => (row.environmentIsWorktree ? [[row.id, row.environmentBranchName ?? "worktree"]] : [])));
    this.threads = orderThreads(
      toThreads(rows.map(sourceOf)).map((thread) => ({ ...thread, projectName: names.get(thread.projectId) ?? "", worktree: copies.get(thread.id) ?? null })),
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

  /** Which of these folders have Git, on whatever machine they are. One that is away cannot say, and no thread starts there. */
  private async withGit<Source extends { hostId: string; path: string }>(sources: Source[], here: string | null) {
    const found = new Set(sources.filter(({ hostId, path }) => hostId === here && existsSync(join(path, ".git"))));
    const away = Map.groupBy(sources.filter(({ hostId }) => hostId !== here), ({ hostId }) => hostId);
    await Promise.all(
      [...away].map(async ([hostId, there]) => {
        const git = ({ path }: Source) => posix.join(path, ".git");
        const { existence } = await this.bb.sdk.hosts.pathsExist({ hostId, paths: there.map(git), signal: AbortSignal.timeout(3000) });
        for (const source of there) if (existence[git(source)]) found.add(source);
      }).map((asked) => asked.catch(() => {})),
    );
    return found;
  }

  /** What is set in bb for all threads: how Enter reaches an agent at work, and whether there is more than the usual speed. */
  private readGeneral(general?: { steerActiveThreadOnEnter?: boolean; allowFastServiceTier?: boolean }) {
    const [steers, fast] = [general?.steerActiveThreadOnEnter ?? this.steers, general?.allowFastServiceTier ?? this.fast];
    const news = steers !== this.steers || fast !== this.fast;
    [this.steers, this.fast] = [steers, fast];
    return news;
  }
  /** It may have been changed in bb a moment ago. Tells how Enter reaches an agent at work. */
  async refreshGeneral() {
    const config = await this.bb.sdk.system.config().catch(() => null);
    if (this.readGeneral(config?.generalSettings)) this.changed();
    return this.steers;
  }

  /** A new thread may do what the last one of its project could, and is as fast. bb may have begun that a moment ago. */
  async refreshLast() {
    const { projects } = this.bb.sdk;
    const asked = this.projects.map(async ({ id }) => [id, await projects.defaultExecutionOptions({ projectId: id }).catch(() => null)] as const);
    const last = new Map(await Promise.all(asked));
    let news = false;
    for (const project of this.projects) {
      const now = last.get(project.id);
      if (!now || (now.permissionMode === project.mode && now.providerId === project.speed?.providerId && now.serviceTier === project.speed.tier)) continue;
      [project.mode, project.speed, news] = [now.permissionMode, speedOf(now), true];
    }
    if (news) this.changed();
  }

  /** What there is on a machine, by provider. `models`: null if it does not say. */
  private async offers(hostId: string | null, there: { hostId: string; signal: AbortSignal } | { hostId?: undefined } = {}) {
    const { providers, system } = this.bb.sdk;
    const available = (await providers.list(there)).filter((provider) => provider.available);
    return Promise.all(
      available.map(async (provider) => {
        const { id: providerId, displayName: providerName, capabilities } = provider;
        const options = await system.executionOptions({ ...there, providerId, preferCached: true }).catch(() => null);
        const models = options?.models.map((model) => ({
          providerId,
          providerName,
          id: model.model,
          name: model.displayName,
          isDefault: model.isDefault,
          efforts: model.supportedReasoningEfforts.map((effort) => effort.reasoningEffort),
          defaultEffort: model.defaultReasoningEffort ?? null,
          untold: model.reasoningDiscovery === "unknown",
          guarded: capabilities.permissionModes.includes("accept-edits"),
          modes: hostId ? { [hostId]: modesOf(capabilities.permissionModes, options.permissionCeiling) } : {},
          tiers: hostId ? { [hostId]: tiersOf(provider, model) } : {},
        }));
        this.actions.set(providerId, provider.composerActions ?? []);
        this.speeds.set(speedKey(hostId, providerId), tiersOf(provider));
        for (const model of [...(options?.selectedOnlyModels ?? []), ...(options?.models ?? [])]) this.speeds.set(speedKey(hostId, providerId, model.model), tiersOf(provider, model));
        return { hostId, providerId, models: models?.length ? models : null };
      }),
    );
  }

  private async loadCatalog() {
    const { projects, hosts, system } = this.bb.sdk;
    const [listed, here, machines] = await Promise.all([
      projects.list({ includePersonal: true }),
      system.config().then(({ primaryHostId, generalSettings }) => {
        this.readGeneral(generalSettings);
        return primaryHostId;
      }, () => null),
      hosts.list().catch(() => []),
    ]);
    const repos = await this.withGit(listed.flatMap((project) => project.sources), here);
    this.projects = await Promise.all(
      listed.map(async (project) => {
        const [execution, last] = await Promise.all([
          projects.newThreadExecution({ projectId: project.id }).catch(() => null),
          projects.defaultExecutionOptions({ projectId: project.id }).catch(() => null),
        ]);
        const source = project.sources.find((source) => source.isDefault) ?? project.sources[0];
        return {
          id: project.id,
          name: project.name,
          personal: project.kind === "personal",
          hostId: source?.hostId ?? null,
          repo: source !== undefined && repos.has(source),
          providerId: execution?.providerId ?? null,
          model: execution?.model ?? null,
          effort: last?.reasoningLevel ?? null,
          mode: last?.permissionMode ?? null,
          speed: last ? speedOf(last) : null,
        };
      }),
    );
    // The agents may be on another machine than bb.
    const others = machines.filter(({ id, status }) => id !== here && status === "connected");
    const [near, ...far] = await Promise.all([this.offers(here), ...others.map(({ id }) => this.offers(id, { hostId: id, signal: AbortSignal.timeout(5000) }).catch(() => []))]);
    const all = [...near, ...far.flat()];
    this.complete = all.length > 0 && near.every(({ models }) => models);
    const models = new Map<string, ModelInfo>();
    for (const { hostId, providerId, models: told } of all) {
      const on = hostId ? [hostId] : [];
      // A provider that is silent for a moment keeps the models it had.
      for (const model of told ?? this.models.filter((model) => model.providerId === providerId && on.every((id) => model.hosts.includes(id)))) {
        const key = `${providerId}/${model.id}`, known = models.get(key);
        const modes = Object.fromEntries(on.map((id) => [id, model.modes[id] ?? []]));
        const tiers = Object.fromEntries(on.map((id) => [id, model.tiers[id] ?? []]));
        models.set(key, known ? { ...known, hosts: [...known.hosts, ...on], modes: { ...known.modes, ...modes }, tiers: { ...known.tiers, ...tiers } } : { ...model, hosts: on, modes, tiers });
      }
    }
    this.models = [...models.values()];
    this.catalogAt = this.complete ? Date.now() : 0;
  }

  /** `order`: of the list on screen, which has to stay as it is. Null: nobody is looking at it. */
  snapshot(revision: number, settings: PsstSettings, { service, sparing }: Pick<Speech, "service" | "sparing">, limits: Limits[], update: Update | null = null, order: string[] | null = null): Snapshot {
    const { aliases: _aliases, enabled: _enabled, router: _router, ...visible } = settings;
    const fresh = arrange(this.threads, settings.groupByProject);
    return {
      revision,
      settings: visible,
      voice: service,
      sparing,
      steers: this.steers,
      limits,
      update,
      projects: this.projects,
      models: this.fast ? this.models : this.models.map((model) => ({ ...model, tiers: Object.fromEntries(model.hosts.map((id) => [id, []])) })),
      tiers: this.chosen.all,
      threads: this.threads,
      list: order ? arrange(this.threads, settings.groupByProject, order) : fresh,
      fresh,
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
      projectName: this.projects.find((project) => project.id === thread.projectId)?.name ?? "",
      status,
      runs: options && { providerId: thread.providerId, model: options.model, effort: options.reasoningLevel ?? null },
      mode: options?.permissionMode ?? null,
      modes: (host && this.models.find((model) => model.providerId === thread.providerId && model.modes[host])?.modes[host]) || [],
      tier: options?.serviceTier ?? null,
      tiers: !this.fast ? [] : (options && this.speeds.get(speedKey(host, thread.providerId, options.model))) ?? this.speeds.get(speedKey(host, thread.providerId)) ?? null,
      hostId: host,
      context: usage && { used: usage.usedTokens, size: usage.modelContextWindow },
      editable: thread.canEditMessages,
      items,
      before: "timelinePage" in timeline ? timeline.timelinePage.olderCursor : null,
      thinking: "activeThinking" in timeline && timeline.activeThinking != null,
      background: inBackground(timeline),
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
