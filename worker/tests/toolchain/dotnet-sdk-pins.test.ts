import { expect, test } from "bun:test";
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";

const root = join(import.meta.dir, "..", "..", "..");
const read = (path: string) => readFileSync(join(root, path), "utf8");
const tools: Record<string, string> = Bun.TOML.parse(read(".mise.toml")).tools;

test("mise names the SDK dotnet-core, the alias Renovate can update, not dotnet", () => {
  expect(Object.keys(tools)).not.toContain("dotnet");
  expect(Object.keys(tools)).toContain("dotnet-core");
});

test("mise, global.json and the deploy SDK image pin one .NET SDK", () => {
  const pins: Record<string, string | undefined> = {
    ".mise.toml": tools["dotnet-core"] ?? tools["dotnet"],
    "worker/global.json": JSON.parse(read("worker/global.json")).sdk.version,
  };
  for (const file of readdirSync(join(root, ".woodpecker")).filter((name) => name.endsWith(".yaml")).sort()) {
    const images = read(join(".woodpecker", file)).matchAll(/mcr\.microsoft\.com\/dotnet\/sdk:([0-9][^@\s]*)/g);
    for (const [index, image] of [...images].entries()) {
      pins[`.woodpecker/${file} SDK image ${index + 1}`] = image[1];
    }
  }
  expect(Object.keys(pins).some((name) => name.startsWith(".woodpecker/"))).toBe(true);
  expect(pins).toEqual(Object.fromEntries(Object.keys(pins).map((name) => [name, pins["worker/global.json"]])));
});
