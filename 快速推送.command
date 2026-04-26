#!/bin/bash
# 后续日常使用：一键提交 + 推送当前所有变更
# 在 Finder 里双击运行

set -e

cd "$(dirname "$0")"
echo "==> 当前目录: $(pwd)"

# 显示变更
echo "==> 当前变更:"
git status --short

# 自动生成提交信息（带日期）
COMMIT_MSG="update: $(date +%Y-%m-%d\ %H:%M)"

# 允许用户自定义提交信息
echo ""
read -p "提交信息（直接回车使用默认: $COMMIT_MSG）: " USER_MSG
if [ -n "$USER_MSG" ]; then
    COMMIT_MSG="$USER_MSG"
fi

git add .
if git diff --cached --quiet; then
    echo "    无变更可提交"
else
    git commit -m "$COMMIT_MSG"
fi

echo "==> 推送到远程"
git push

echo ""
echo "✅ 推送完成"
read -p "按回车键关闭窗口..."
