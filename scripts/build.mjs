import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";

const manifest = fileURLToPath(new URL("../../visn-ui/bridge/Cargo.toml", import.meta.url));
const result = spawnSync("cargo", [
  "build", "--locked", "--release", "--target", "wasm32-unknown-unknown",
  "--manifest-path", manifest,
], { stdio: "inherit" });
if (result.error) throw result.error;
process.exitCode = result.status ?? 1;
