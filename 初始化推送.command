#!/bin/bash
# 一键初始化并推送到远程仓库
# 使用方法：在 Finder 里双击此文件即可运行

set -e

cd "$(dirname "$0")"
echo "==> 当前目录: $(pwd)"

# 1) 清理沙箱遗留的 lock 文件
echo "==> 清理 lock 文件"
rm -f .git/index.lock

# 2) 配置用户信息（如已存在不会覆盖全局）
git config user.name "XDDyyds"
git config user.email "maoguoqing3@gmail.com"

# 3) 确认 remote
echo "==> 当前 remote:"
git remote -v

# 4) 提交本地文件
echo "==> 添加并提交本地文件"
git add .
if git diff --cached --quiet; then
    echo "    （无新变更，跳过 commit）"
else
    git commit -m "docs: 添加 MySQL 与 Redis 中高级面试复习手册"
fi

git branch -M main

# 5) 拉取远程 README 合并
echo "==> 拉取远程 main 分支并合并（允许不相关历史）"
git pull origin main --allow-unrelated-histories --no-rebase -m "merge: 合并远程 README" || {
    echo ""
    echo "❌ 合并失败，可能是冲突。请手动处理："
    echo "   1. git status 查看冲突文件"
    echo "   2. 编辑文件解决冲突"
    echo "   3. git add . && git commit -m 'merge: 解决冲突'"
    echo "   4. git push -u origin main"
    exit 1
}

# 6) 推送
echo "==> 推送到远程"
git push -u origin main

echo ""
echo "✅ 全部完成！"
echo "   仓库地址: https://github.com/XDDyyds/AI-Study"
echo ""
read -p "按回车键关闭窗口..."
