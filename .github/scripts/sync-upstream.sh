#!/usr/bin/env bash
set -euo pipefail

UPSTREAM_URL="${UPSTREAM_URL:-https://github.com/kunkundi/crossdesk-web-client.git}"
UPSTREAM_BRANCH="${UPSTREAM_BRANCH:-main}"
TARGET_BRANCH="${TARGET_BRANCH:-main}"

git config user.name "github-actions[bot]"
git config user.email "41898282+github-actions[bot]@users.noreply.github.com"

if ! git remote get-url upstream >/dev/null 2>&1; then
  git remote add upstream "$UPSTREAM_URL"
else
  git remote set-url upstream "$UPSTREAM_URL"
fi
git fetch --no-tags upstream "$UPSTREAM_BRANCH"
UPSTREAM_SHA="$(git rev-parse "upstream/$UPSTREAM_BRANCH")"
UPSTREAM_SHORT="${UPSTREAM_SHA:0:7}"

TMPDIR="$(mktemp -d)"
trap 'rm -rf "$TMPDIR"' EXIT
CONFIG_FILE="$TMPDIR/crossdesk-config.html"
UPSTREAM_TREE="$TMPDIR/upstream"

python3 - "$CONFIG_FILE" <<'PY'
import re
import sys
from pathlib import Path

html = Path("index.html").read_text(encoding="utf-8")
pattern = re.compile(
    r"(?m)^[ \t]*<script>\s*window\.CROSSDESK_CONFIG\s*=\s*\{.*?\};\s*</script>[ \t]*\n",
    re.S,
)
match = pattern.search(html)
if not match:
    raise SystemExit("index.html 中未找到 CROSSDESK_CONFIG，终止同步以保护自定义配置")
Path(sys.argv[1]).write_text(match.group(0), encoding="utf-8")
PY

mkdir -p "$UPSTREAM_TREE"
git archive "$UPSTREAM_SHA" | tar -x -C "$UPSTREAM_TREE"

rsync -a --delete \
  --exclude='.git/' \
  --exclude='.github/' \
  --exclude='.nojekyll' \
  "$UPSTREAM_TREE/" ./

python3 - "$CONFIG_FILE" <<'PY'
import json
import re
import sys
from pathlib import Path

config_html = Path(sys.argv[1]).read_text(encoding="utf-8")

pattern = re.compile(
    r"(?m)^[ \t]*<script>\s*window\.CROSSDESK_CONFIG\s*=\s*\{.*?\};\s*</script>[ \t]*\n",
    re.S,
)
control_pattern = re.compile(
    r"(?m)^[ \t]*<script\s+src=[\"']control\.js[^\"']*[\"'][^>]*></script>",
)

index_path = Path("index.html")
html = index_path.read_text(encoding="utf-8")
html = pattern.sub("", html)

match = control_pattern.search(html)
if not match:
    raise SystemExit("index.html 中未找到 control.js 脚本标签，无法插入自定义配置")
html = html[: match.start()] + config_html + html[match.start() :]
index_path.write_text(html, encoding="utf-8")

manifest_path = Path("manifest.json")
if manifest_path.exists():
    data = json.loads(manifest_path.read_text(encoding="utf-8"))
    data["start_url"] = "./"
    manifest_path.write_text(
        json.dumps(data, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )

Path(".nojekyll").write_text("", encoding="utf-8")
PY

python3 - <<'PY'
import json
import re
from pathlib import Path

html = Path("index.html").read_text(encoding="utf-8")
match = re.search(r"window\.CROSSDESK_CONFIG\s*=\s*\{.*?\};", html, re.S)
assert match, "CROSSDESK_CONFIG missing"
assert "wss://free.jdydhking.fun" in match.group(0), "free signalingUrl changed"
assert html.count("CROSSDESK_CONFIG") == 1, "duplicate CROSSDESK_CONFIG"
assert Path(".nojekyll").exists(), ".nojekyll missing"
manifest_path = Path("manifest.json")
if manifest_path.exists():
    assert json.loads(manifest_path.read_text(encoding="utf-8")).get("start_url") == "./"
print("公开站配置保护校验通过：CROSSDESK_CONFIG、.nojekyll、manifest start_url 正常")
PY

git add -A
if git diff --cached --quiet; then
  echo "公开仓库已是最新上游内容，无需提交。"
  exit 0
fi

git commit -m "Sync upstream main (${UPSTREAM_SHORT})"
git push origin "HEAD:$TARGET_BRANCH"
echo "公开仓库同步完成并已推送：${UPSTREAM_SHORT}"
