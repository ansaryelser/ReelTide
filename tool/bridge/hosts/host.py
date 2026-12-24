"""One request per interpreter. Paths and configuration are operator-supplied."""
import contextlib
import importlib.util
import json
import sys
from pathlib import Path


def dispatch(module, method, args, config):
    if hasattr(module, "handle"):
        return module.handle(method, args, config)
    target = module.Spider()
    if hasattr(target, "init"):
        target.init(config)
    page = args.get("page", 1)
    if method == "home":
        value = target.homeContent(True)
        if isinstance(value, str):
            value = json.loads(value)
        if not args.get("categories") and not value.get("list") and hasattr(target, "homeVideoContent"):
            more = target.homeVideoContent()
            if isinstance(more, str):
                more = json.loads(more)
            value["list"] = more.get("list", [])
        return value
    if method == "category":
        return target.categoryContent(args["id"], str(page), True, {})
    if method == "search":
        import inspect
        search = target.searchContent
        if len(inspect.signature(search).parameters) >= 3:
            return search(args["keyword"], False, page)
        return search(args["keyword"], False)
    if method == "detail":
        return target.detailContent([args["id"]])
    if method == "play":
        return target.playerContent(args.get("flag", ""), args["id"], [])
    raise ValueError("Unknown method")


request = json.loads(sys.stdin.buffer.read())
with contextlib.redirect_stdout(sys.stderr):
    path = Path(sys.argv[1])
    sys.path.append(str(path.parent))
    spec = importlib.util.spec_from_file_location("source_plugin", path)
    plugin = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(plugin)
    result = dispatch(plugin, request["method"], request["params"], request["config"])
body = result if isinstance(result, str) else json.dumps(result)
sys.stdout.buffer.write(body.encode("utf-8"))
