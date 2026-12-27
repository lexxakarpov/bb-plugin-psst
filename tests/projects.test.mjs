import assert from "node:assert/strict";
import { mkdir, mkdtemp, readdir, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { createProject, projectName } from "../lib/projects.ts";

async function setup(t, { projects = [], fail = false } = {}) {
  const home = await mkdtemp(join(tmpdir(), "psst-projects-"));
  t.after(() => rm(home, { recursive: true, force: true }));
  const created = [];
  const bb = { sdk: {
    system: { config: async () => ({ primaryHostId: "host_1" }) },
    projects: {
      list: async () => projects,
      create: async (args) => {
        if (fail) throw new Error("bb refused");
        created.push(args);
        return { id: "proj_new" };
      },
    },
  } };
  return { home, bb, created };
}

test("a project gets its own folder in ~/projects", async (t) => {
  const { home, bb, created } = await setup(t);
  assert.deepEqual(await createProject(bb, "karamelka", home), { projectId: "proj_new" });
  assert.deepEqual(created, [{ name: "karamelka", source: { type: "local_path", hostId: "host_1", path: join(home, "projects", "karamelka") } }]);
  assert.deepEqual(await readdir(join(home, "projects")), ["karamelka"]);
});

test("a name bb already knows is refused before anything is made", async (t) => {
  const { home, bb, created } = await setup(t, { projects: [{ name: "Spark" }] });
  await assert.rejects(createProject(bb, "spark", home), /already has a project called Spark/);
  assert.deepEqual([created, await readdir(home)], [[], []]);
});

test("a refusal by bb leaves no empty folder, and never touches one that was there", async (t) => {
  const { home, bb } = await setup(t, { fail: true });
  await assert.rejects(createProject(bb, "karamelka", home), /refused/);
  assert.deepEqual(await readdir(join(home, "projects")), []);
  await mkdir(join(home, "projects", "old"));
  await assert.rejects(createProject(bb, "old", home), /refused/);
  await writeFile(join(home, "projects", "old", "file"), "x");
  await assert.rejects(createProject(bb, "old", home), /refused/);
  assert.deepEqual(await readdir(join(home, "projects", "old")), ["file"]);
});

test("a name cannot lead out of the folder", () => {
  for (const name of ["..", "../x", "a/b", "a\\b", ".hidden", "a:b", "a\nb", "  "]) assert.equal(projectName.safeParse(name).success, false, name);
  for (const name of ["karamelka", "Мой проект", "v2.0"]) assert.equal(projectName.parse(` ${name} `), name);
});
