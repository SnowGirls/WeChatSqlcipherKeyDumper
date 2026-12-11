# `__got` / `__la_symbol_ptr` 与 stub 实测笔记

配套源码：

- `stub.c` —— 最小用例，只调用一个 `printf`
- `stub_multi.c` —— 调用 9 个外部函数，能看清「stub 表」和「槽位表」不是一一对应

本文所有输出都来自真实编译、真实反汇编、真实运行，不是示意图。

环境：

```text
macOS 27.2.1
Xcode 27.2 / Apple LLVM 21.0.0（llvm-objdump）
arm64（Apple Silicon）
```

> 地址会随编译参数、SDK 版本小幅浮动，**重点看形状和偏移，不要背地址**。

---

## 0. 一页速览

```text
调用方
  bl  __stubs[i]                 ← 固定不变（编译期生成）
        │
        ▼
__stubs[i]（12 字节，3 条指令）
  adrp x16, 页基址               ← 链接期已定死
  ldr  x16, [x16, 槽位偏移]       ← 链接期已定死
  br   x16                       ← 真正跳转
        │
        ▼
槽位（8 字节）：__got 或 __la_symbol_ptr
  内容 = 真实函数地址              ← 只有这里会变（dyld 绑定 / fishhook 改写）
```

四条铁律：

1. **stub 是一条固定跳板**，源码里的每次调用都 `bl` 到同一个 stub，永不改变。
2. **`adrp` / `ldr` 里的立即数在链接时就算好了**，运行时 CPU 不认识 `@PAGE`、`@PAGEOFF`。
3. **ASLR 不影响这两个立即数**，因为 `adrp` 编码的是「页差」，代码段和数据段一起平移。
4. **Hook 改的是槽位里的 8 字节，不是指令**；槽位地址固定，内容可变。

---

## 1. 编译与工具准备

```bash
cd docs/__got__la_symbol_ptr

# A. 普通版：现代链接器默认，chained fixups，启动时一次性绑定
clang -arch arm64 -O0 -o /tmp/stub        stub.c
clang -arch arm64 -O0 -o /tmp/stub_multi  stub_multi.c

# B. 惰性版：退回经典的「首次调用才绑定」
clang -arch arm64 -O0 -Wl,-no_fixup_chains -o /tmp/stub_multi_lazy stub_multi.c
```

两版跑起来输出完全一样，区别只在**绑定时机**和**槽位所在节**。

用到的工具：

| 工具 | 用途 |
|---|---|
| `otool -l` | 看段 / 节结构、地址、size、flags |
| `otool -s <seg> <sect>` | 看节的原始字节 |
| `xcrun llvm-objdump --macho --section=...` | 反汇编指定节 |
| `xcrun dyld_info -fixups` | 看每个槽位绑定到谁（含 lazy-bind） |
| `xcrun dyld_info -section <seg> <sect>` | **最直观**：把槽位连同符号名一起列出来 |
| `nm -m` | 看符号表（含 `__dyld_private` 这类局部符号） |
| `DYLD_PRINT_BINDINGS=1` | 运行时打印「谁被绑定到哪个地址」 |

---

## 2. 实验一：单函数，看清 stub 的三条指令

### 2.1 `stub.c`

```c
#include <stdio.h>

int main(void) {
    printf("hello stub\n");
    return 0;
}
```

### 2.2 反汇编

```bash
xcrun llvm-objdump --macho --arch=arm64 --disassemble  --section=__stubs /tmp/stub
```

```text
/tmp/stub:
_main:
100000460:      ff 83 00 d1     sub     sp, sp, #0x20
100000464:      fd 7b 01 a9     stp     x29, x30, [sp, #0x10]
100000468:      fd 43 00 91     add     x29, sp, #0x10
10000046c:      08 00 80 52     mov     w8, #0x0
100000470:      e8 0b 00 b9     str     w8, [sp, #0x8]
100000474:      bf c3 1f b8     stur    wzr, [x29, #-0x4]
100000478:      00 00 00 90     adrp    x0, 0 ; 0x100000000
10000047c:      00 80 12 91     add     x0, x0, #0x4a0 ; literal pool for: "hello stub\n"
100000480:      05 00 00 94     bl      0x100000494 ; symbol stub for: _printf
100000484:      e0 0b 40 b9     ldr     w0, [sp, #0x8]
100000488:      fd 7b 41 a9     ldp     x29, x30, [sp, #0x10]
10000048c:      ff 83 00 91     add     sp, sp, #0x20
100000490:      c0 03 5f d6     ret
Contents of (__TEXT,__stubs) section
100000494:      30 00 00 90     adrp    x16, 4 ; 0x100004000
100000498:      10 02 40 f9     ldr     x16, [x16] ; literal pool symbol address: _printf
10000049c:      00 02 1f d6     br      x16
```

`_main` 里对它的调用：

```text
100000480:  bl 0x100000494 ; symbol stub for: _printf
```

第一跳：`bl __stubs[0]`；

第二跳：`br x16`（x16 来自槽位）。

### 2.3 源码写法 vs 机器码

| 汇编源码 | 机器码里实际是 |
|---|---|
| `adrp x16, __la_symbol_ptr@PAGE` | `adrp x16, 4`（立即数已经是页差） |
| `ldr x16, [x16, __la_symbol_ptr@PAGEOFF]` | `ldr x16, [x16]`（偏移已经是 0） |
| `br x16` | `br x16` |

`adrp x16, 4` 的 4 是「页差 4 页」：

```text
stub 所在页 :  0x100000000
槽位所在页 :  0x100004000
页差       :  0x4000 = 4 页
```

反汇编器注释 `; 0x100004000` 是它帮你还原的目标页地址。

### 2.4 三个「值」的确定时机

| 东西 | 何时确定 | 运行时会变吗 |
|---|---|---|
| `adrp` 的页差立即数 | 链接时 | 否 |
| `ldr` 的页内偏移立即数 | 链接时 | 否 |
| 槽位里那 8 字节（函数地址） | 运行时（启动 / 首次调用） | **会变** |

一句话：**槽位地址固定，槽位内容可变。**

### 2.5 为什么 ASLR 不影响立即数

`adrp` 编码的是**相对页差**：

```text
编码值 = (page(槽位) - page(stub)) / 4096
```

ASLR 把整个镜像一起平移，两者差值不变：

```text
stub: base + 0x494   → 页 base+0x000
槽位: base + 0x4000  → 页 base+0x4000
页差: 0x4000 = 4 页   ← 恒不变
```

所以 dyld **不需要修改任何指令**，也就不需要处理代码签名。

---

## 3. 实验二：多函数，看清 stub 表 ≠ 槽位表

### 3.1 `stub_multi.c`

```c
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static int local_add(int a, int b) {   // 内部函数：没有 stub
    return a + b;
}

int main(int argc, char **argv) {
    char buf[128];
    const char *s = argc > 1 ? argv[1] : "default";
    size_t n = strlen(s);              // _strlen
    if (n > sizeof(buf) - 1) n = sizeof(buf) - 1;
    memcpy(buf, s, n);                 // ___memcpy_chk
    buf[n] = '\0';

    printf("s=%s n=%zu\n", buf, n);    // _printf
    puts("puts line");                 // _puts
    fprintf(stderr, "local_add=%d\n", local_add(1, 2));  // _fprintf + __stderrp

    time_t t = time(NULL);             // _time
    void *p = malloc(32);              // _malloc
    free(p);                           // _free

    printf("t=%ld\n", (long)t);
    return 0;
}
```

### 3.2 `__stubs` 全量转储（普通版）

```bash
xcrun llvm-objdump --macho --arch=arm64 --disassemble --section=__stubs /tmp/stub_multi
```

```text
100000600:  adrp x16, 4 ; 0x100004000
100000604:  ldr  x16, [x16, #0x8]   ; _strlen
100000608:  br   x16
10000060c:  adrp x16, 4 ; 0x100004000
100000610:  ldr  x16, [x16, #0x10]  ; ___memcpy_chk
100000614:  br   x16
100000618:  adrp x16, 4 ; 0x100004000
10000061c:  ldr  x16, [x16, #0x18]  ; _printf
100000620:  br   x16
100000624:  adrp x16, 4 ; 0x100004000
100000628:  ldr  x16, [x16, #0x20]  ; _puts
10000062c:  br   x16
100000630:  adrp x16, 4 ; 0x100004000
100000634:  ldr  x16, [x16, #0x30]  ; _fprintf
100000638:  br   x16
10000063c:  adrp x16, 4 ; 0x100004000
100000640:  ldr  x16, [x16, #0x38]  ; _time
100000644:  br   x16
100000648:  adrp x16, 4 ; 0x100004000
10000064c:  ldr  x16, [x16, #0x40]  ; _malloc
100000650:  br   x16
100000654:  adrp x16, 4 ; 0x100004000
100000658:  ldr  x16, [x16, #0x48]  ; _free
10000065c:  br   x16
100000660:  adrp x16, 4 ; 0x100004000
100000664:  ldr  x16, [x16, #0x50]  ; ___stack_chk_fail
100000668:  br   x16
```

每 12 字节一个 stub（3 条 × 4 字节），共 9 个。

### 3.3 三个关键观察

**观察 1：9 个 stub 的 `adrp` 完全相同**

```text
全部是 adrp x16, 4 → 0x100004000
因为 __got 只有 0x58 字节，整体落在同一页（4KB）内
```

这也说明了为什么要拆成 `adrp + ldr` 两条：**页基址共享，只有页内偏移个性化**。

**观察 2：偏移每次 +8**

```text
+0x08 = 槽位[1]
+0x10 = 槽位[2]
...
+0x50 = 槽位[10]
```

8 字节 = 一个指针。

**观察 3：stub 序号 ≠ 槽位序号**

```text
第 1 个 stub (_strlen)   读 +0x08，不是 +0x00
第 5 个 stub (_fprintf)  读 +0x30，跳过了 +0x28
```

看 `__got` 里到底放着什么就明白了：

```bash
xcrun dyld_info -section __DATA_CONST __got /tmp/stub_multi
```

```text
0x100004000  ___stack_chk_guard     ← 全局变量指针，不是函数
0x100004008  _strlen                ← 第 1 个 stub
0x100004010  ___memcpy_chk
0x100004018  _printf
0x100004020  _puts
0x100004028  ___stderrp             ← stderr 文件指针，数据符号
0x100004030  _fprintf               ← 第 5 个 stub
0x100004038  _time
0x100004040  _malloc
0x100004048  _free
0x100004050  ___stack_chk_fail
```

`__got` 里躺着三类东西：

| 类型 | 例子 | 有 stub 吗 |
|---|---|---|
| 函数 | `_printf`、`_malloc` | 有 |
| 数据符号 | `___stack_chk_guard`、`___stderrp` | 没有（代码直接 `adrp+ldr` 读值） |
| 栈保护失败处理 | `___stack_chk_fail` | 有 |

结论：**槽位表 = 所有需要动态绑定的东西；stub 表 = 其中「函数」那部分。**
两套表索引不对齐，stub 靠自己的 `ldr` 偏移去对应自己的槽位。

### 3.4 这对 hook 意味着什么

这正是 `原理-fishhook-vs-interpose.md` 里 fishhook 要绕一大圈的根源：

```text
不能「第 i 个 stub 对应第 i 个槽位」
必须走：section->reserved1
        → 间接符号表（indirect symbol table）
        → nlist
        → 字符串表拿到符号名
        → 才能确认「这个槽位是 _CCCrypt 吗」
```

### 3.5 顺带观察：stub 的顺序

本例中 stub 顺序是：

```text
_strlen → ___memcpy_chk → _printf → _puts → _fprintf → _time → _malloc → _free → ___stack_chk_fail
```

基本就是源码里**首次引用**的顺序，最后补上编译器插入的栈保护函数。

---

## 4. 实验三：惰性绑定版（`-no_fixup_chains`）

### 4.1 节结构差异

```text
普通版：__text  __stubs  __cstring  __unwind_info  __got
惰性版：__text  __stubs  __stub_helper  __cstring  __unwind_info  __got  __la_symbol_ptr  __data
                          ↑ 多了                                                  ↑ 多了
```

| | 普通版 | 惰性版 |
|---|---|---|
| 槽位所在节 | `__DATA_CONST,__got` | `__DATA,__la_symbol_ptr` |
| 节 flags | `0x6` = S_NON_LAZY_SYMBOL_POINTERS | `0x7` = S_LAZY_SYMBOL_POINTERS |
| 绑定时机 | 启动时一次性绑完 | 首次调用才绑 |
| 栈保护用的数据符号 | 也在 `__got` | 仍在 `__got` |

### 4.2 `__stubs`：形状一样，换了页

```bash
xcrun llvm-objdump --macho --arch=arm64 --disassemble --section=__stubs /tmp/stub_multi_lazy
```

```text
100000758:  adrp x16, 8 ; 0x100008000   ← 8 页，指向 __DATA 里的 __la_symbol_ptr
10000075c:  ldr  x16, [x16]             ; _strlen
100000760:  br   x16
100000764:  adrp x16, 8 ; 0x100008000
100000768:  ldr  x16, [x16, #0x8]       ; ___memcpy_chk
...
1000007b8:  adrp x16, 8 ; 0x100008000
1000007bc:  ldr  x16, [x16, #0x40]      ; ___stack_chk_fail
1000007c0:  br   x16
```

差异只有：**目标页不同**（`0x100004000` → `0x100008000`），
**偏移从 0 开始**（这个节里只有函数，没有数据符号来占位）。

### 4.3 `__stub_helper` 解剖

```bash
xcrun llvm-objdump --macho --arch=arm64 --disassemble --section=__stubs --section=__stub_helper /tmp/stub_multi_lazy
```

```text
1000007c4:  adrp x17, 8 ; 0x100008000     ┐
1000007c8:  add  x17, x17, #0x48          │ 公共入口（只有一份）
1000007cc:  stp  x16, x17, [sp, #-0x10]!  │ x16 = lazy 绑定信息偏移
1000007d0:  adrp x16, 4 ; 0x100004000     │ x17 = &__dyld_private
1000007d4:  ldr  x16, [x16, #0x8]         │ 取 dyld_stub_binder
1000007d8:  br   x16                      ┘

1000007dc:  ldr w16, 0x1000007e4          ┐
1000007e0:  b   0x1000007c4               │ 每个符号一份小桩
1000007e4:  udf #0x0                      ┘ 立即数是 lazy info 偏移
1000007e8:  ldr w16, 0x1000007f0
1000007ec:  b   0x1000007c4
1000007f0:  udf #0xe
1000007f4:  ldr w16, 0x1000007fc
1000007f8:  b   0x1000007c4
1000007fc:  udf #0x22
...
```

> 勘误 / 易错点：`add x17, x17, #0x48` 得到的 `0x100008048` **不是** `__la_symbol_ptr` 的基址，
> 而是 `__DATA,__data` 里 `__dyld_private` 的地址（它正好紧跟 `__la_symbol_ptr`）。
> 文件里它是 8 个 0 字节，**由 dyld 在加载镜像时填好**，用来告诉 binder「这是哪个镜像的延迟绑定表」。
>
> ```bash
> nm -m /tmp/stub_multi_lazy | grep dyld_private
> # 0000000100008048 (__DATA,__data) non-external __dyld_private
> ```

`udf` 后面那些数值（`0x0`、`0xe`、`0x22`、`0x30`…）是**该符号在 lazy binding info 里的偏移**，
不是数组下标，长度也不是固定的 8 字节。

### 4.4 `__la_symbol_ptr` 的初始内容

```bash
otool -s __DATA __la_symbol_ptr /tmp/stub_multi_lazy
```

```text
0000000100008000  000007dc 00000001   ← 0x1000007dc
0000000100008008  000007e8 00000001   ← 0x1000007e8
0000000100008010  000007f4 00000001
0000000100008018  00000800 00000001
0000000100008020  0000080c 00000001
0000000100008028  00000818 00000001
0000000100008030  00000824 00000001
0000000100008038  00000830 00000001
0000000100008040  0000083c 00000001
```

**每个槽位初始都指向 `__stub_helper` 里它专属的那个小桩**，而不是指向 `dyld_stub_binder`，也不是空。

### 4.5 首次调用发生了什么（完整链路）

以 `_printf` 为例。它的槽位是 `0x100008010`，初值 `0x1000007f4`（指向自己的小桩）。

```text
调用方
  bl  __stubs[2]                      ── 第一跳：固定，永不改变
        │
        ▼
__stubs[2]（adrp + ldr + br）
  ldr x16, [0x100008010]              ── 读槽位
        │
        ▼
槽位 0x100008010 的内容
  ├─ 首次调用前: 0x1000007f4  ← 指向 __stub_helper 里的「小桩」
  └─ 绑定后:    &_printf      ← 指向真实函数
        │ （首次调用走这边）
        ▼
小桩 0x1000007f4（每个符号一份，8 字节代码 + 4 字节数据）
  ldr w16, 0x1000007fc    ← 读出自己专属的编号 0x22
  b   0x1000007c4         ── 第二跳：跳到公共入口
        │
        ▼
公共入口 0x1000007c4（全体符号共用一份）
  stp x16, x17, [sp,#-16]!   ← 把「编号 + &__dyld_private」压栈
  ldr x16, [dyld_stub_binder]
  br  x16                    ── 第三跳：交给 dyld
        │
        ▼
dyld_stub_binder
  查符号 → 找到 &_printf
  写回槽位 0x100008010        ← 关键：槽位被改写
  跳去执行 _printf
```

**为什么要分「小桩」和「公共入口」两级？**

这是一个很经典的**节省体积**的设计：

| | 小桩（每符号一份） | 公共入口（全体共用一份） |
|---|---|---|
| 大小 | 12 字节 | 24 字节 |
| 职责 | 提供「我是谁」——lazy info 偏移 | 干活——调 dyld_stub_binder |
| 数量 | 9 个（本例） | 1 个 |

公共入口只有一份，所以它不可能知道自己是为哪个符号服务的。
**每个符号的身份信息就藏在小桩里**——那个 `udf #0x22` 其实是数据，不是指令，
`ldr w16, 字面量地址` 把它读进 `w16` 带给 binder。

如果没有小桩，就得给每个符号复制一整份公共入口（24 字节 × 9），
或者让 stub 直接传参——都会更大。

**两个容易忽略的点：**

1. **小桩是通过「槽位」被找到的，不是写死在 stub 里的。**
   stub 的 `ldr` 偏移固定，但它读到的**内容**在首次调用后变了。
   绑定之后 `ldr x16, [x16, #0x10]` 读到的就是真实地址，`br x16` 直接跳走——
   **小桩从此变成死代码**，永远不会再被执行，但它还留在 `__stub_helper` 里占着那 12 字节。

2. **槽位初值和小桩是严格一一对应的。**

   ```text
   槽位 0x100008000 → 0x1000007dc（_strlen 小桩）
   槽位 0x100008008 → 0x1000007e8（___memcpy_chk 小桩）
   槽位 0x100008010 → 0x1000007f4（_printf 小桩）
   ...
   槽位 0x100008040 → 0x10000083c（___stack_chk_fail 小桩）
   ```

   每对小桩相差 12 字节，槽位相差 8 字节——链接器生成时就配好了对。

**一句话：**

> **stub 是固定的门，槽位是门后指路的牌子；牌子第一次指着「问路处的小柜台」（小桩），
> 小柜台把你的编号报给总台（公共入口 → binder），总台处理完顺手把牌子改成真实目的地。
> 第二次来，牌子已经直指目的地，柜台废弃。**

这就是「惰性绑定只慢第一次」的全部机制。

---

## 5. 实验四：运行时观察绑定

### 5.1 普通版（启动时全绑完）

```bash
DYLD_PRINT_BINDINGS=1 /tmp/stub_multi
```

```text
<stub_multi/bind#0> -> 0x2067d2ea0 <libsystem_c.dylib/___stack_chk_guard>)
<stub_multi/bind#1> -> 0x19e4deb40 <libsystem_platform.dylib/__platform_strlen>)
<stub_multi/bind#2> -> 0x199536ca0 <libsystem_c.dylib/___memcpy_chk>)
<stub_multi/bind#3> -> 0x19955ed7c <libsystem_c.dylib/_printf>)
...
```

注意 `_strlen` 实际绑到的是 `__platform_strlen`——**dyld 可以把符号解析到 dylib 里的另一个实现**（platform 优化版本）。所以「槽位里的地址」和「源码里的符号名」也不总是字面一致。

### 5.2 惰性版（首次调用时绑）

```text
<stub_multi_lazy/bind#0> -> <___stack_chk_guard>    ← __got，启动时
<stub_multi_lazy/bind#1> -> <___stderrp>            ← __got，启动时
<stub_multi_lazy/bind#2> -> <dyld_stub_binder>      ← __got，启动时
<stub_multi_lazy/bind#3> -> <__platform_strlen>     ← __la_symbol_ptr，首次调用
...
```

同时能看到 rebase 把文件里的 `0x1000007dc` 变成带 ASLR 偏移的地址：

```text
fixup: *0x0104914000 = 0x000000010490C7DC <rebase>
```

### 5.3 用 `dyld_info -fixups` 看完整表

```bash
xcrun dyld_info -fixups /tmp/stub_multi_lazy
```

```text
__DATA          __la_symbol_ptr  0x100008000      rebase  0x1000007DC
...
__DATA_CONST    __got            0x100004008      bind    libSystem/dyld_stub_binder
__DATA_CONST    __got            0x100004010      bind    libSystem/___stderrp
__DATA          __la_symbol_ptr  0x100008000      lazy-bind  libSystem/_strlen
__DATA          __la_symbol_ptr  0x100008010      lazy-bind  libSystem/_printf
...
```

`rebase` / `bind` / `lazy-bind` 三种记录，正好对应「改地址、启动时填、首次调用填」。

---

## 6. 两套机制总对照

| 维度 | 普通版（chained fixups） | 惰性版（`-no_fixup_chains`） |
|---|---|---|
| 槽位节 | `__DATA_CONST,__got` | `__DATA,__la_symbol_ptr` |
| 节 flags | `0x6`（非惰性） | `0x7`（惰性） |
| 磁盘上槽位内容 | chained fixup 编码（不是地址） | `__stub_helper` 小桩地址 |
| 填充者 | dyld，启动时 | 首次调用时，`dyld_stub_binder` |
| 额外节 | 无 | `__stub_helper`、`__data`（`__dyld_private`） |
| stub 指令 | `adrp + ldr + br` | 同样 `adrp + ldr + br` |
| 首次调用开销 | 无（已绑好） | 一次符号解析 |
| 能否被 fishhook 改写 | 可以（改 8 字节） | 可以（改 8 字节） |

> 注意：chained fixups 下磁盘上的槽位原始字节长这样：
>
> ```text
> 0000000100004000   00000000 80100000
> ```
>
> 这不是地址，而是「下一条链指针 + 绑定序号」的编码，dyld 启动时解码。

---

## 7. 其他平台 / 变体

| 场景 | 形状 | 跳转指令 |
|---|---|---|
| arm64 惰性 stub | `adrp + ldr + br` | `br` |
| arm64 非惰性 GOT | `adrp + ldr + blr` | `blr`（要写 x30） |
| arm64e 认证 stub（`__auth_stubs`） | `adrp + add + ldr + braa` | `braa`（带指针认证） |
| x86_64 惰性 stub | `jmp *slot(%rip)` | `jmp`（一条指令） |
| 同镜像内调用（静态链接） | `bl 符号` | `bl` |

`/bin/ls` 的 arm64e 切片实测：

```text
90000031 910a4231 f9400230 d71f0a11
  ↓
adrp x17, ...
add  x17, x17, ...
ldr  x16, [x17]
braa x16, x17        ← Branch with Authentication and Register
```

`braa` 跳转前要验证指针签名，所以 arm64e 上 hook 槽位还要考虑 PAC 签名问题。

x86_64 因为支持 `rip` 相对寻址，一条指令里就能表达「下一条指令地址 ± 32 位偏移」，
所以不需要拆成 `adrp + ldr`。

---

## 8. 回到原文档：这与 fishhook / interpose 的关系

| | `__DATA,__interpose` | fishhook |
|---|---|---|
| 生效时机 | dyld 加载阶段 | 进程运行后（如 constructor 里） |
| 改什么 | 让 dyld 把绑定指向你的函数 | 直接改写槽位 8 字节 |
| 写保护 | dyld 内部处理 | 需要 `vm_protect(..., VM_PROT_COPY)` |
| 覆盖范围 | 弱符号 / 动态导入 | 同左 |
| 对静态链接符号 | 无效 | 无效（压根没有槽位） |

两种方法能生效的大前提都是：**存在槽位**，也就是存在「动态导入」。

WeChat 的 SQLCipher 如果是**静态编译进主二进制**的：
源码里的调用是 `bl _sqlite3_key` 这种**同镜像直接跳转**，
没有 stub、没有槽位、没有符号表间接项——
这时 fishhook 和 interpose 都无能为力，只能走指令 patch 或直接调 API。

---

## 9. 命令速查

```bash
# ---------- 编译 ----------
clang -arch arm64 -O0 -o /tmp/stub        stub.c
clang -arch arm64 -O0 -o /tmp/stub_multi  stub_multi.c
clang -arch arm64 -O0 -Wl,-no_fixup_chains -o /tmp/stub_multi_lazy stub_multi.c

# ---------- 段 / 节 ----------
otool -l /tmp/stub_multi | grep -E 'sectname|segname|addr|size|flags'

# ---------- stub 反汇编（注意：两个下划线，且不要加 --disassemble） ----------
xcrun llvm-objdump --macho --arch=arm64 --section=__stubs        /tmp/stub
xcrun llvm-objdump --macho --arch=arm64 --section=__stubs        /tmp/stub_multi
xcrun llvm-objdump --macho --arch=arm64 --section=__stub_helper  /tmp/stub_multi_lazy

# ---------- 槽位是谁（最直观） ----------
xcrun dyld_info -section __DATA_CONST __got        /tmp/stub_multi
xcrun dyld_info -section __DATA __la_symbol_ptr    /tmp/stub_multi_lazy

# ---------- 原始字节 ----------
otool -s __DATA_CONST __got      /tmp/stub_multi
otool -s __DATA __la_symbol_ptr  /tmp/stub_multi_lazy

# ---------- 绑定表 ----------
xcrun dyld_info -fixups /tmp/stub_multi
xcrun dyld_info -fixups /tmp/stub_multi_lazy
xcrun dyld_info -imports /tmp/stub_multi_lazy

# ---------- 运行时 ----------
DYLD_PRINT_BINDINGS=1 /tmp/stub_multi
DYLD_PRINT_BINDINGS=1 /tmp/stub_multi_lazy

# ---------- 符号 ----------
nm -m /tmp/stub_multi_lazy | grep -i dyld_private
nm -m /tmp/stub         | grep -i printf
```

---

## 10. 踩坑记录

### 10.1 节名少写一个下划线

```bash
--section=_stubs     # 找不到，llvm-objdump 不报错，直接 dump __text 符号
--section=__stubs    # 正确
```

Mach-O 节名一律以 `__` 开头：

```text
段：__TEXT  __DATA  __DATA_CONST  __LINKEDIT
节：__text  __stubs  __stub_helper  __cstring  __got  __la_symbol_ptr
```

### 10.2 `--disassemble` + `--section` 组合行为怪

在 Apple LLVM 21.0.0（Xcode 27.2）上，`--disassemble --section=__stubs` 会先 dump `__text` 的符号，
再追加指定节；看起来像过滤失效。**去掉 `--disassemble` 反而干净**：

```bash
xcrun llvm-objdump --macho --arch=arm64 --section=__stubs a.out
```

### 10.3 `otool -tvV` 看不到 stub

它只反汇编 `__text` 里的函数符号，不碰 `__stubs`。用 `llvm-objdump --section` 或 `otool -s` 看字节。

### 10.4 fat 二进制会看错架构

`/bin/ls`、`/bin/cat` 等都是 fat（x86_64 + arm64e）。
`otool -s` 默认打印第一个切片，`llvm-objdump` 默认可能给你 x86_64。
一定要显式加 `--arch=arm64`，或先 `lipo -info` 看清楚。

### 10.5 栈保护会偷偷加符号

`stub_multi` 里出现 `___stack_chk_guard`、`___stack_chk_fail`，不是你写的，
是编译器默认开启的栈保护（SSP）插入的。
`-fno-stack-protector` 可以去掉，但保留它们更能看清「数据符号也占槽位」这件事。

### 10.6 惰性版其实是编译参数控制的，不是代码控制

```bash
-Wl,-no_fixup_chains
```

不加它，现代链接器默认走 chained fixups + 启动时绑定，`__la_symbol_ptr` 根本不会出现。

---

## 11. 一句话总结

> **stub 按「被调用的函数」一个一份，槽位按「所有动态绑定项」排一张表（含数据符号），
> 两者靠 `ldr` 的偏移对齐而不是靠序号；
> 指令里的地址在链接期定死，运行时唯一会变的是槽位里那 8 个字节。**
