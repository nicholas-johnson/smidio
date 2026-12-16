"""Run after building both packages in debug mode on macOS."""
import json
import subprocess
import tempfile
from pathlib import Path

package = Path(__file__).resolve().parents[2]
cli = package / ".build/debug/explainer-tool"
server = package / ".build/debug/explainer-tool-mcp"
clip = package.parent / "cliptool/.build/debug/clip-tool"


def run(*args):
    return json.loads(subprocess.check_output(args, timeout=90))


with tempfile.TemporaryDirectory() as temp:
    project = Path(temp) / "Example"
    run(clip, "project", "create", project, "--preset", "shorts")
    timeline = project / "timelines/Example.json"
    original = timeline.read_bytes()
    with subprocess.Popen([server], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as mcp:
        def rpc(method, **params):
            mcp.stdin.write(json.dumps(dict(jsonrpc="2.0", id=1, method=method, params=params)) + "\n")
            mcp.stdin.flush()
            return json.loads(mcp.stdout.readline())["result"]

        def call(action, **fields):
            args = dict(project=str(project), name="flow", **fields)
            result = rpc("tools/call", name="explainer_" + action, arguments=args)
            assert not result.get("isError"), result
            return result["content"]

        rpc("initialize", protocolVersion="2025-03-26")
        assert len(rpc("tools/list")["tools"]) == 6
        call("create", duration=0.2)
        call("write", path="styles/page.css", text="body{background:#183252;color:white}")
        call("write", path="index.html", text="""
        <link rel="stylesheet" href="styles/page.css"><h1>Step one</h1>
        <script>window.render = s => document.querySelector('h1').style.opacity = s.progress</script>""")
        preview = call("preview", times=[0, 0.2])
        assert preview[1]["data"].startswith("iVBOR") and preview[1] != preview[2]
        first = json.loads(call("render")[0]["text"])
        assert (first["width"], first["height"], first["frames"]) == (1080, 1920, 6)
        movie = (project / first["media"]).read_bytes()
        call("write", path="styles/page.css", text="h1{color:blue}")
        second = json.loads(call("render", width=320, height=180, fps=24, duration=0.5, transparent=True)[0]["text"])
        assert second["version"] == 2 and second["frames"] == 12
        assert (project / first["media"]).read_bytes() == movie
        mcp.stdin.close()
        mcp.wait(timeout=10)
    assert run(cli, "list", "--project", project)["explainers"][0]["versions"] == [1, 2]
    source = project / "explainers/flow/v1/source"
    assert "#183252" in (source / "styles/page.css").read_text()
    result = run(cli, "render", "--project", project, "--name", "copy", "--source", source,
                 "--width", "320", "--height", "180", "--duration", "5")
    assert result["frames"] == 150
    assert timeline.read_bytes() == original
    run(clip, "clips", "add", "--project", project, "--track", "video", "--media", first["media"])
    assert first["media"] in json.loads(timeline.read_text())["video"][0].values()
    print("MCP, CLI and Clip Tool handoff passed")
