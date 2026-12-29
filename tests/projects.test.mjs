import assert from "node:assert/strict";
import { mkdir, mkdtemp, readdir, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { createProject, folderOf, projectName } from "../lib/projects.ts";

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
  return { home, folder: join(home, "projects"), bb, created };
}

test("a project gets its own folder in the one for new projects", async (t) => {
  const { home, folder, bb, created } = await setup(t);
  assert.deepEqual(await createProject(bb, "romashka", folder), { projectId: "proj_new" });
  assert.deepEqual(created, [{ name: "romashka", source: { type: "local_path", hostId: "host_1", path: join(home, "projects", "romashka") } }]);
  assert.deepEqual(await readdir(join(home, "projects")), ["romashka"]);
});

test("a name bb already knows is refused before anything is made", async (t) => {
  const { home, folder, bb, created } = await setup(t, { projects: [{ name: "Spark" }] });
  await assert.rejects(createProject(bb, "spark", folder), /already has a project called Spark/);
  assert.deepEqual([created, await readdir(home)], [[], []]);
});

test("a refusal by bb leaves no empty folder, and never touches one that was there", async (t) => {
  const { home, folder, bb } = await setup(t, { fail: true });
  await assert.rejects(createProject(bb, "romashka", folder), /refused/);
  assert.deepEqual(await readdir(join(home, "projects")), []);
  await mkdir(join(home, "projects", "old"));
  await assert.rejects(createProject(bb, "old", folder), /refused/);
  await writeFile(join(home, "projects", "old", "file"), "x");
  await assert.rejects(createProject(bb, "old", folder), /refused/);
  assert.deepEqual(await readdir(join(home, "projects", "old")), ["file"]);
});

test("the folder for new projects may begin with ~, and nothing is made beside it", () => {
  assert.deepEqual(["~/projects", " ~/Code ", "~", "/srv/work"].map((typed) => folderOf(typed, "/Users/mila")), ["/Users/mila/projects", "/Users/mila/Code", "/Users/mila", "/srv/work"]);
  for (const typed of ["projects", "", "~other/x"]) assert.throws(() => folderOf(typed, "/Users/mila"), /no full path/);
});

test("a name cannot lead out of the folder", () => {
  for (const name of ["..", "../x", "a/b", "a\\b", ".hidden", "a:b", "a\nb", "  "]) assert.equal(projectName.safeParse(name).success, false, name);
  for (const name of ["romashka", "Мой проект", "v2.0"]) assert.equal(projectName.parse(` ${name} `), name);
});
