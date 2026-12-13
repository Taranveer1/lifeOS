#!/usr/bin/env python3
"""Exercise the LifeOS stdio MCP server against a disposable demo workspace."""
import json
import subprocess
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path

executable = Path(sys.argv[1] if len(sys.argv) > 1 else "build/Products.noindex/LifeOS.app/Contents/MacOS/LifeOS").resolve()
with subprocess.Popen([str(executable), "--mcp", "--demo"], stdin=subprocess.PIPE,
                      stdout=subprocess.PIPE, text=True) as server:
    sequence = 0

    def request(method, params=None):
        global sequence
        sequence += 1
        server.stdin.write(json.dumps({"jsonrpc": "2.0", "id": sequence, "method": method, "params": params or {}}) + "\n")
        server.stdin.flush()
        response = json.loads(server.stdout.readline())
        assert response["id"] == sequence and "error" not in response, response
        return response["result"]

    def call(name, expect_error=False, **arguments):
        result = request("tools/call", {"name": name, "arguments": arguments})
        assert bool(result.get("isError")) == expect_error, (name, result)
        return result["content"][0]["text"]

    def record(name, **arguments):
        return json.loads(call(name, **arguments))[0]

    assert request("initialize", {"protocolVersion": "2025-11-25"})["protocolVersion"] == "2025-11-25"
    assert request("ping") == {}
    tools = {tool["name"] for tool in request("tools/list")["tools"]}
    assert tools >= {"search_items", "get_day", "get_item", "create_item", "update_item", "complete_task", "link_items", "undo_edit"}
    call("undo_edit", expect_error=True)
    for removed_kind in ("habit", "collection"):
        call("create_item", kind=removed_kind, title="Retired type", expect_error=True)
    due = datetime.now(timezone.utc).replace(hour=12, minute=0, second=0, microsecond=0) + timedelta(days=2)
    task = record("create_item", kind="task", title="MCP round trip", date=due.isoformat())
    note = record("create_item", kind="note", title="Disposable agenda", body="First draft")
    call("update_item", id=note["id"], body="Updated")
    assert record("get_item", id=note["id"])["body"] == "Updated"
    assert task["id"] in [item["id"] for item in json.loads(call("search_items", query="MCP round trip"))]
    assert task["id"] in [item["id"] for item in json.loads(call("get_day", date=due.astimezone().date().isoformat()))]
    assert record("link_items", id=task["id"], target=note["id"])["links"] == [note["id"]]
    assert record("complete_task", id=task["id"], completed=True)["completed"]
    call("undo_edit")
    assert not record("get_item", id=task["id"])["completed"]
    call("update_item", id=task["id"], state="unknown", expect_error=True)
    call("get_item", id="missing", expect_error=True)
    server.stdin.close()
    assert server.wait(timeout=20) == 0
print("MCP stdio passed initialization, tools discovery, all 8 tools and invalid inputs.")
