#!/usr/bin/env bash
#
# update.sh — 重新產生心智圖並部署到 GitHub Pages
#
# 用法：
#   1. 編輯這個資料夾裡的 hakc_cheri_mindmap.md
#   2. 跑 ./update.sh
#
# 它會：重新產生 index.html → 自動修正網頁標題 → commit & push。
# 約 1 分鐘後 https://haohao-brian.github.io/ 就會更新。

set -euo pipefail

# 切到腳本所在的資料夾（= repo 根目錄），這樣不管你從哪裡呼叫它都沒問題
cd "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

MD="hakc_cheri_mindmap.md"
OUT="index.html"

if [ ! -f "$MD" ]; then
  echo "❌ 找不到 $MD —— 請把要編輯的 markdown 放在這個資料夾裡。"
  exit 1
fi

# 從 frontmatter 讀 title: 那一行，拿來當網頁 <title>
TITLE="$(sed -n 's/^title:[[:space:]]*//p' "$MD" | head -n1)"
[ -z "$TITLE" ] && TITLE="Mindmap"

echo "▶ 產生 $OUT ..."
npx -y markmap-cli@latest "$MD" -o "$OUT" --no-open

# markmap 產出的標題固定是 "Markmap"，換成 frontmatter 裡的 title
TITLE="$TITLE" perl -i -pe 's{<title>Markmap</title>}{"<title>".$ENV{TITLE}."</title>"}e' "$OUT"

echo "▶ 部署到 GitHub ..."
git add -A
if git diff --cached --quiet; then
  echo "（沒有任何變更，不需要部署）"
  exit 0
fi
git commit -m "update mindmap"
git push

echo "✅ 完成！約 1 分鐘後 https://haohao-brian.github.io/ 會更新。"
