#ifndef WEIXIN_EMOJI_DUMPER_H
#define WEIXIN_EMOJI_DUMPER_H

#include <limits.h>

// 把表情缓存与 kvcomm 镜像到 dumpdir，下游 App 无需完全磁盘访问权限。
// 账号从 db_paths 的 xwechat_files/<account>/ 前缀提取（会跳过 all_users），
// 输出（app_data 与 xwechat_files 同级，与沙盒 Documents 布局一致）：
//   dumpdir/xwechat_files/<account>/business/emoticon
//   dumpdir/app_data/net/kvcomm
void wx_mirror_emoji_caches(const char *home, const char *dumpdir,
                            const char (*db_paths)[PATH_MAX], int db_count);

#endif
