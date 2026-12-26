//! The bridge against the core's docs/json.md: every request in it, sent through the C ABI, must
//! come back as the response printed under it.

use isn_bridge::{RESPONSE, UNREADABLE, isn_free, isn_respond};
use serde_json::Value;
use std::path::PathBuf;
use std::process::Command;

/// The copy of docs/json.md the Dart tests read, beside the Dart package.
const FIXTURE: &str = concat!(
    env!("CARGO_MANIFEST_DIR"),
    "/../../packages/isn_core/test/fixtures/json.md"
);

/// Calls the exported function as a host does.
fn call(request: &[u8]) -> (i32, String) {
    let (mut out, mut out_len) = (std::ptr::null_mut(), 0);
    let status = unsafe { isn_respond(request.as_ptr(), request.len(), &mut out, &mut out_len) };
    let text =
        String::from_utf8(unsafe { std::slice::from_raw_parts(out, out_len) }.to_vec()).unwrap();
    unsafe { isn_free(out, out_len) };
    (status, text)
}

/// The body of every ```json fence, with the line it starts on.
fn json_fences(text: &str) -> Vec<(usize, String)> {
    let mut fences = Vec::new();
    let mut lines = text.lines().enumerate();
    while let Some((i, line)) = lines.next() {
        if line.trim_end() == "```json" {
            let body: Vec<&str> = lines
                .by_ref()
                .map(|(_, l)| l)
                .take_while(|l| l.trim_end() != "```")
                .collect();
            fences.push((i + 2, body.join("\n")));
        }
    }
    fences
}

fn direct_isn_manifest(meta: &Value) -> &str {
    let root = meta["resolve"]["root"].as_str().expect("metadata root");
    let node = meta["resolve"]["nodes"]
        .as_array()
        .unwrap()
        .iter()
        .find(|node| node["id"] == root)
        .expect("bridge in the resolved dependency graph");
    let dependency = node["deps"]
        .as_array()
        .unwrap()
        .iter()
        .find(|dep| {
            dep["name"] == "isn"
                && dep["dep_kinds"]
                    .as_array()
                    .unwrap()
                    .iter()
                    .any(|kind| kind["kind"].is_null())
        })
        .expect("direct isn dependency")["pkg"]
        .as_str()
        .unwrap();
    meta["packages"]
        .as_array()
        .unwrap()
        .iter()
        .find(|package| package["id"] == dependency)
        .expect("direct isn package")["manifest_path"]
        .as_str()
        .unwrap()
}

/// docs/json.md of the `isn` this crate is built against, found through `cargo metadata`.
fn dependency_docs() -> Vec<u8> {
    let out = Command::new(env!("CARGO"))
        .args([
            "metadata",
            "--format-version",
            "1",
            "--locked",
            "--manifest-path",
            concat!(env!("CARGO_MANIFEST_DIR"), "/Cargo.toml"),
        ])
        .output()
        .unwrap();
    assert!(
        out.status.success(),
        "{}",
        String::from_utf8_lossy(&out.stderr)
    );
    let meta: Value = serde_json::from_slice(&out.stdout).unwrap();
    let manifest = PathBuf::from(direct_isn_manifest(&meta));
    std::fs::read(manifest.parent().unwrap().join("docs/json.md")).unwrap()
}

#[test]
fn dependency_docs_selects_the_bridge_isn_not_a_transitive_copy() {
    let metadata = serde_json::json!({
        "resolve": {
            "root": "bridge",
            "nodes": [{
                "id": "bridge",
                "deps": [
                    {"name": "isn", "pkg": "direct", "dep_kinds": [{"kind": null}]},
                    {"name": "visn", "pkg": "visn", "dep_kinds": [{"kind": null}]}
                ]
            }]
        },
        "packages": [
            {"id": "transitive", "name": "isn", "manifest_path": "wrong/Cargo.toml"},
            {"id": "direct", "name": "isn", "manifest_path": "right/Cargo.toml"}
        ]
    });
    assert_eq!(direct_isn_manifest(&metadata), "right/Cargo.toml");
}

#[test]
fn the_fixture_is_the_dependency_docs_byte_for_byte() {
    let fixture = std::fs::read(FIXTURE).unwrap();
    assert!(
        fixture == dependency_docs(),
        "{FIXTURE} differs from the docs/json.md of the pinned isn: copy it again"
    );
}

#[test]
fn every_response_in_docs_json_comes_back_through_the_c_abi() {
    let text = std::fs::read_to_string(FIXTURE).unwrap();
    let fences = json_fences(&text);
    let mut fences = fences.iter();
    let mut pairs = 0;
    while let Some((line, body)) = fences.next() {
        let request: Value =
            serde_json::from_str(body).unwrap_or_else(|e| panic!("json.md:{line}: {e}"));
        if request.get("source").is_none() {
            continue;
        }
        let (line, want) = fences
            .next()
            .unwrap_or_else(|| panic!("json.md:{line}: no response after the request"));
        let want: Value =
            serde_json::from_str(want).unwrap_or_else(|e| panic!("json.md:{line}: {e}"));
        let (status, got) = call(body.as_bytes());
        assert_eq!(status, RESPONSE, "json.md:{line}: {got}");
        let got: Value = serde_json::from_str(&got).unwrap();
        assert_eq!(got, want, "json.md:{line}: the response differs");
        pairs += 1;
    }
    assert!(pairs > 0, "json.md has no request");
}

#[test]
fn an_unreadable_request_reports_all_current_request_fields() {
    let text = std::fs::read_to_string(FIXTURE)
        .unwrap()
        .replace("\r\n", "\n");
    let example = text.split("$ echo '").nth(1).expect("the example in VIII");
    let (request, _) = example.split_once("' | isn json\n").unwrap();
    // The pinned documentation's error predates the added editor request fields.
    let actual = "invalid request: unknown field `budjet`, expected one of `source`, `query`, `at`, `budget`, `outline`, `semantic_tokens`, `hover`, `definition`, `execution`, `upflow` at line 1 column 23";
    assert_eq!(call(request.as_bytes()), (UNREADABLE, actual.to_string()));
    assert_eq!(call(b"").0, UNREADABLE);
}

#[test]
fn a_byte_order_mark_is_skipped_as_isn_json_skips_it() {
    let request =
        "\u{feff}{\"source\": \"x() {\\n    [⇒] : 1,\\n}\\n\", \"query\": \"x\", \"at\": \"0\"}";
    let (status, response) = call(request.as_bytes());
    assert_eq!(status, RESPONSE);
    assert_eq!(
        serde_json::from_str::<Value>(&response).unwrap()["display"],
        "1"
    );
}
