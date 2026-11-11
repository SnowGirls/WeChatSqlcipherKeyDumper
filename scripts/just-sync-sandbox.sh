#!/usr/bin/env bash
# 用法:   bash scripts/just-sync-sandbox.sh
#         bash scripts/just-sync-sandbox.sh --src <WeChat Documents> --out <输出目录>
# 作用:   复用已抓到的 wechat_db_keys.json，不注入 WeChat、不重新抓 key，
#         只从 WeChat 沙盒 Documents 把最新数据库及配套文件同步到 out/，
#         并校验 salt 均有密钥。本脚本不解密；下一步请调用 decrypt-dbs.sh
#         导出明文副本（见结尾提示）。
# 前置:   曾成功运行过 run-all.sh（out/wechat_db_keys.json 存在且非空）；
#         当前终端能读沙盒 Documents（否则需给终端「完全磁盘访问权限」）。
# 环境:   WX_SYNC_SRC   沙盒 Documents 路径（默认自动定位 com.tencent.xinWeChat 容器）
#         WX_DUMP_DIR   输出目录（默认 WeChatSqlcipherKeyDumper/out）
# 说明:   微信运行中也可同步；每个库的 db/-wal/-shm 先复制到临时文件再原子替换，
#         同步后按 salt 校验，缺密钥的库会单独列出而不是静默失败。
# 下一步: bash scripts/decrypt-dbs.sh
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_ARG=""
SRC_ARG=""

while [ $# -gt 0 ]; do
    case "$1" in
        --src) SRC_ARG="$2"; shift 2 ;;
        --out) OUT_ARG="$2"; shift 2 ;;
        -h|--help)
            sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'
            exit 0 ;;
        *) echo "未知参数: $1（可用 --src/--out）" >&2; exit 2 ;;
    esac
done

OUT="${OUT_ARG:-${WX_DUMP_DIR:-$ROOT/out}}"
KEYS="$OUT/wechat_db_keys.json"

say() { printf '%s\n' "$*"; }
die() { echo "$*" >&2; exit 1; }

# --- 前置检查 ---------------------------------------------------------------
[ -f "$KEYS" ] || die "缺少密钥文件: $KEYS
先完整运行一次 bash scripts/run-all.sh 抓取密钥。"
KEY_COUNT=$(python3 - "$KEYS" <<'PY'
import json, sys
try:
    d = json.load(open(sys.argv[1]))
except Exception:
    print(0); raise SystemExit
print(sum(1 for k in d if not k.startswith("_")))
PY
)
[ "${KEY_COUNT:-0}" -gt 0 ] || die "$KEYS 中没有可用密钥（只有占位项）。
请先完整运行一次 bash scripts/run-all.sh。"

if [ -n "$SRC_ARG" ]; then
    DOCS="$SRC_ARG"
else
    DOCS="${WX_SYNC_SRC:-}"
    if [ -z "$DOCS" ]; then
        DOCS="$HOME/Library/Containers/com.tencent.xinWeChat/Data/Documents"
    fi
fi
[ -d "$DOCS/xwechat_files" ] || die "找不到沙盒目录: $DOCS/xwechat_files
请用 --src 指定 WeChat 的 Documents 路径（一般不需指定）。"

ACCOUNT_DIR=$(python3 - "$KEYS" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
print(d.get("_account_dir") or d.get("_account") or "")
PY
)
[ -n "$ACCOUNT_DIR" ] || die "$KEYS 缺少 _account_dir/_account，无法确定账号目录。"

SRC_DB="$DOCS/xwechat_files/$ACCOUNT_DIR/db_storage"
[ -d "$SRC_DB" ] || die "找不到账号数据目录: $SRC_DB
（账号可能已切换或目录名变化；如换了账号请重新运行 run-all.sh。）"

say "账号目录 : $ACCOUNT_DIR"
say "沙盒来源 : $DOCS"
say "输出目录 : $OUT"
say "复用密钥 : ${KEY_COUNT} 条 (${KEYS})"

if pgrep -f 'WeChat\.app/Contents/MacOS/WeChat' >/dev/null 2>&1; then
    say "提示     : 检测到 WeChat 正在运行；同步期间请尽量少操作，避免复制到半写入状态。"
fi

# --- 同步 -------------------------------------------------------------------
# 每个库的 db/-wal/-shm 先写 .synctmp，全部就绪后再原子替换，降低跨文件错配。
sync_db() {
    local src="$1" dst="$2"
    [ -f "$src" ] || return 0
    mkdir -p "$(dirname "$dst")"
    if ! cp -f "$src" "$dst.synctmp" 2>/dev/null; then
        say "  ! 复制失败: $src"
        return 1
    fi
    mv -f "$dst.synctmp" "$dst"
}

COPIED=0
FAILED=0
say
say "同步数据库（db + -wal/-shm）..."
while IFS= read -r src; do
    rel="${src#"$DOCS"/xwechat_files/}"
    dst="$OUT/xwechat_files/$rel"
    ok=1
    for suf in "" "-wal" "-shm"; do
        sync_db "$src$suf" "$dst$suf" || ok=0
    done
    if [ "$ok" = "1" ]; then
        COPIED=$((COPIED + 1))
    else
        FAILED=$((FAILED + 1))
    fi
done < <(find "$DOCS/xwechat_files" -type f -iname '*.db' | LC_ALL=C sort)
if [ "$FAILED" -gt 0 ]; then
    say "  完成 $COPIED 个库，失败 $FAILED 个"
else
    say "  完成 $COPIED 个库"
fi

# 表情缓存（整棵目录覆盖）
EMO_SRC="$DOCS/xwechat_files/$ACCOUNT_DIR/business/emoticon"
EMO_DST="$OUT/xwechat_files/$ACCOUNT_DIR/business/emoticon"
emo_n=0
if [ -d "$EMO_SRC" ]; then
    rm -rf "$EMO_DST.synctmp"
    if cp -R "$EMO_SRC" "$EMO_DST.synctmp" 2>/dev/null; then
        rm -rf "$EMO_DST"
        mv "$EMO_DST.synctmp" "$EMO_DST"
        emo_n=$(find "$EMO_DST" -type f | wc -l | tr -d ' ')
    else
        rm -rf "$EMO_DST.synctmp"
        say "  ! 表情缓存复制失败"
    fi
fi
say "同步表情缓存: ${emo_n} file(s)"

# app_data/login 与 app_data/net/kvcomm（与沙盒同路径布局）
for sub in "login" "net/kvcomm"; do
    a_src="$DOCS/app_data/$sub"
    a_dst="$OUT/app_data/$sub"
    n=0
    if [ -d "$a_src" ]; then
        rm -rf "$a_dst.synctmp"
        if cp -R "$a_src" "$a_dst.synctmp" 2>/dev/null; then
            rm -rf "$a_dst"
            mv "$a_dst.synctmp" "$a_dst"
            n=$(find "$a_dst" -type f | wc -l | tr -d ' ')
        else
            rm -rf "$a_dst.synctmp"
            say "  ! app_data/$sub 复制失败"
        fi
    fi
    say "同步 app_data/$sub: ${n} file(s)"
done

# --- salt 覆盖检查 ----------------------------------------------------------
say
say "校验 salt 是否都有密钥..."
MISSING=$(python3 - "$OUT/xwechat_files" "$KEYS" <<'PY'
import json, os, sys
root, keys_path = sys.argv[1], sys.argv[2]
keys = {k for k in json.load(open(keys_path)) if not k.startswith("_")}
missing = []
for dirpath, _, names in os.walk(root):
    for n in names:
        if not n.lower().endswith(".db") or n.endswith("_decrypted.db"):
            continue
        p = os.path.join(dirpath, n)
        try:
            with open(p, "rb") as f:
                salt = f.read(16).hex()
        except OSError:
            continue
        if salt == "53514c69746520666f726d6174203300":  # 明文库，无需 key
            continue
        if salt not in keys:
            missing.append(os.path.relpath(p, root))
print("\n".join(missing))
PY
)
if [ -n "$MISSING" ]; then
    say "  ⚠️ 以下库的 salt 没有对应密钥（可能换了账号或新增库）："
    printf '%s\n' "$MISSING" | sed 's/^/     /'
    say "     这些库无法解密；如需补齐，请重新运行 run-all.sh 抓取。"
else
    say "  全部库均有密钥"
fi

say
say "下一步，请调用 decrypt-dbs.sh 来导出明文副本："
say "  bash $ROOT/scripts/decrypt-dbs.sh"
