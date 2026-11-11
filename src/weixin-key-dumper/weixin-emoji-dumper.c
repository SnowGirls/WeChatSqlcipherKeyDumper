// 表情缓存 / kvcomm 镜像，与密钥抓取主流程解耦。
//
// 微信沙箱内的 dumper 可以读容器，而宿主机上的浏览器进程通常被 TCC 挡住，
// 因此在抓取 DB 时顺手把表情缓存与 kvcomm（内含 seed 文件名）复制到 dump 目录，
// 浏览器即可只靠镜像解密预览，不需要“完全磁盘访问权限”。

#include "weixin-emoji-dumper.h"

#include <dirent.h>
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

extern void wx_dumper_log(const char *fmt, ...);

static void mkdir_p(const char *path) {
    char tmp[PATH_MAX];
    snprintf(tmp, sizeof tmp, "%s", path);
    for (char *p = tmp + 1; *p; p++) {
        if (*p == '/') {
            *p = 0;
            mkdir(tmp, 0755);
            *p = '/';
        }
    }
    mkdir(tmp, 0755);
}

static long long copy_file(const char *src, const char *dst) {
    FILE *in = fopen(src, "rb");
    if (!in) return -1;
    char part[PATH_MAX];
    snprintf(part, sizeof part, "%s.part", dst);
    FILE *out = fopen(part, "wb");
    if (!out) {
        fclose(in);
        return -1;
    }
    static unsigned char cbuf[1 << 20];
    size_t n;
    long long total = 0;
    while ((n = fread(cbuf, 1, sizeof cbuf, in)) > 0) {
        if (fwrite(cbuf, 1, n, out) != n) {
            fclose(in);
            fclose(out);
            unlink(part);
            return -1;
        }
        total += (long long)n;
    }
    fclose(in);
    if (fclose(out) != 0) {
        unlink(part);
        return -1;
    }
    if (rename(part, dst) != 0) {
        unlink(part);
        return -1;
    }
    return total;
}

static long long mirror_tree(const char *src, const char *dst, int *count) {
    DIR *d = opendir(src);
    if (!d) {
        wx_dumper_log("cache mirror: opendir %s failed: %s", src, strerror(errno));
        return -1;
    }
    mkdir_p(dst);
    long long total = 0;
    struct dirent *ent;
    while ((ent = readdir(d)) != NULL) {
        if (strcmp(ent->d_name, ".") == 0 || strcmp(ent->d_name, "..") == 0) continue;
        char sp[PATH_MAX], dp[PATH_MAX];
        if (snprintf(sp, sizeof sp, "%s/%s", src, ent->d_name) >= (int)sizeof sp) continue;
        if (snprintf(dp, sizeof dp, "%s/%s", dst, ent->d_name) >= (int)sizeof dp) continue;
        struct stat st;
        if (lstat(sp, &st) != 0) continue;
        if (S_ISDIR(st.st_mode)) {
            long long n = mirror_tree(sp, dp, count);
            if (n > 0) total += n;
        } else if (S_ISREG(st.st_mode) && st.st_size > 0 && st.st_size <= (64LL << 20)) {
            long long n = copy_file(sp, dp);
            if (n >= 0) {
                total += n;
                (*count)++;
            } else {
                wx_dumper_log("cache copy: %s failed", sp);
            }
        }
    }
    closedir(d);
    return total;
}

// 从 DB 路径提取账号目录：.../xwechat_files/<account>/...
// 不能只看第一条路径，扫描顺序可能先遇到 all_users/...
static void collect_account(const char *path, char roots[][PATH_MAX], int *count) {
    if (*count >= 8) return;
    const char *p = strstr(path, "/xwechat_files/");
    if (!p) return;
    p += strlen("/xwechat_files/");
    const char *slash = strchr(p, '/');
    if (!slash || !slash[1]) return;
    if ((int)(slash - p) == 9 && strncmp(p, "all_users", 9) == 0) return;

    int len = (int)(slash - path);
    if (len <= 0 || len >= PATH_MAX) return;
    for (int i = 0; i < *count; i++) {
        if ((int)strlen(roots[i]) == len && strncmp(roots[i], path, (size_t)len) == 0) return;
    }
    memcpy(roots[*count], path, (size_t)len);
    roots[*count][len] = 0;
    (*count)++;
}

void wx_mirror_emoji_caches(const char *home, const char *dumpdir,
                            const char (*db_paths)[PATH_MAX], int db_count) {
    char account_roots[8][PATH_MAX];
    int n_accounts = 0;
    for (int i = 0; i < db_count; i++)
        collect_account(db_paths[i], account_roots, &n_accounts);

    for (int a = 0; a < n_accounts; a++) {
        const char *accroot = account_roots[a];
        const char *accname = strrchr(accroot, '/');
        accname = accname ? accname + 1 : accroot;
        char src[PATH_MAX], dst[PATH_MAX];
        int cnt = 0;
        snprintf(src, sizeof src, "%s/business/emoticon", accroot);
        snprintf(dst, sizeof dst, "%s/xwechat_files/%s/business/emoticon", dumpdir, accname);
        long long nb = mirror_tree(src, dst, &cnt);
        wx_dumper_log("emoticon mirror: %s -> %d file(s), %lld bytes", accname, cnt, nb > 0 ? nb : 0);
    }
    if (n_accounts == 0)
        wx_dumper_log("emoticon mirror: no account directory found in db scan");

    // app_data 在沙盒里与 xwechat_files 同级，镜像也保持同级，
    // 下游可直接按 Documents/ 布局对照。
    static const char *const app_subs[] = {"net/kvcomm", "login"};
    for (size_t i = 0; i < sizeof app_subs / sizeof app_subs[0]; i++) {
        char src[PATH_MAX], dst[PATH_MAX];
        int cnt = 0;
        snprintf(src, sizeof src, "%s/Documents/app_data/%s", home, app_subs[i]);
        snprintf(dst, sizeof dst, "%s/app_data/%s", dumpdir, app_subs[i]);
        long long nb = mirror_tree(src, dst, &cnt);
        wx_dumper_log("app_data mirror: %s -> %d file(s), %lld bytes",
                      app_subs[i], cnt, nb > 0 ? nb : 0);
    }
}
