# 第六周：ARM64 汇编与 Mach-O 文件结构

> 目标：掌握在 Apple Silicon / ARM64 上分析 Mach-O 二进制的能力，理解 ARM64 指令、调用约定、Mach-O 加载命令。
> 预估时间：每天 1~1.5 小时，共 7 天。

---

## Day 1：ARM64 寄存器与基础指令

### 任务 1.1：学习 ARM64 寄存器

| 寄存器 | 用途 |
|---|---|
| X0-X7 | 函数参数 / 返回值 |
| X8 | 间接结果位置 |
| X9-X15 | 临时寄存器 |
| X16-X17 | 链接器/内核使用 |
| X18 | 平台保留 |
| X19-X28 | 被调用者保存 |
| X29 (FP) | 帧指针 |
| X30 (LR) | 链接寄存器 |
| SP | 栈指针 |
| PC | 程序计数器（不能直接访问） |

### 任务 1.2：常见指令

| 指令 | 含义 |
|---|---|
| `MOV X0, X1` | 寄存器间传值 |
| `ADD X0, X1, #5` | X0 = X1 + 5 |
| `SUB X0, X1, X2` | X0 = X1 - X2 |
| `LDR X0, [X1]` | 从内存加载 8 字节 |
| `STR X0, [X1]` | 向内存存储 8 字节 |
| `LDP X0, X1, [SP]` | 从栈加载一对寄存器 |
| `STP X0, X1, [SP, #-16]!` | 向栈存储一对寄存器（前变址） |
| `BL label` | 调用函数，返回地址写入 LR |
| `RET` | 返回，地址来自 LR |
| `CBZ X0, label` | 如果 X0 为 0 则跳转 |
| `B.GT label` | 有符号大于则跳转 |

### 任务 1.3：观察实际代码

编译 `hello.c`（ARM64）：

```bash
clang -O0 -o hello_arm64 hello.c
```

导入 Ghidra，打开 `main`，对比 Listing 里的 ARM64 汇编和 Decompiler。

---

## Day 2：ARM64 函数调用与栈帧

### 任务 2.1：分析函数序言和尾声

典型 ARM64 函数序言：

```asm
SUB SP, SP, #0x30
STP X29, X30, [SP, #0x20]
ADD X29, SP, #0x20
```

尾声：

```asm
LDP X29, X30, [SP, #0x20]
ADD SP, SP, #0x30
RET
```

### 任务 2.2：在 Ghidra 中识别

1. 打开 `hello_arm64` 的 `main`。
2. 找到函数开头和结尾。
3. 确认：
   - 栈帧大小（`SUB SP, SP, #?`）
   - FP/LR 保存位置
   - 局部变量在栈中的偏移

### 任务 2.3：参数传递分析

写程序：

```c
int many_args(int a, int b, int c, int d, int e, int f, int g, int h, int i) {
    return a + b + c + d + e + f + g + h + i;
}
```

编译后分析：
- 前 8 个参数在 X0-X7
- 第 9 个在栈上

---

## Day 3：地址加载与 PIC

### 任务 3.1：理解 ADRP + ADD / LDR

ARM64 使用 **ADR/ADRP + ADD/LDR** 加载地址：

```asm
ADRP X0, #0x1000          ; X0 = 页基址
ADD  X0, X0, #0x234       ; X0 = 完整地址
LDR  X1, [X0]             ; 加载数据
```

### 任务 3.2：观察字符串地址加载

1. 在 `hello_arm64` 的 `main` 里找到 `"secret123"` 的引用。
2. 看 Ghidra 如何显示地址计算。
3. 在 Decompiler 里应该直接显示字符串内容，但 Listing 里会显示 `ADRP/ADD` 或 `ADRP/LDR` 对。

### 任务 3.3：理解位置无关代码（PIC）

macOS 可执行文件通常使用 PIC。思考：
- 为什么需要 ADRP 而不是直接加载 64 位地址？
- ADRP 的页大小是多少？（4KB = 0x1000）

---

## Day 4：Mach-O 文件结构

### 任务 4.1：Mach-O 基础

Mach-O 文件组成：
- Header
- Load Commands
- Segments（__TEXT, __DATA, __LINKEDIT）
- Sections（__text, __cstring, __data 等）

### 任务 4.2：用命令行查看

```bash
otool -h /path/to/binary          # Mach-O header
otool -l /path/to/binary          # Load commands
otool -L /path/to/binary          # 动态库依赖
otool -I /path/to/binary          # 间接符号表
```

### 任务 4.3：对比 Ghidra Memory Map

1. 在 Ghidra 里打开 Memory Map。
2. 对比 `__TEXT/__text`、`__TEXT/__cstring`、`__DATA/__data` 的地址和大小。
3. 确认和 `otool -l` 输出一致。

---

## Day 5：Mach-O 导入与导出

### 任务 5.1：理解 Stubs 和 Lazy Binding

macOS 动态库调用通过 **stubs** 和 **lazy pointer** 实现：

```asm
BL _printf_stub
```

stub 会跳转到 `__la_symbol_ptr` 中存储的真实地址。

### 任务 5.2：分析 printf 调用链

1. 在 `hello_arm64` 里找到 `printf` 调用。
2. 跟踪 `_printf` -> `_printf_stub` -> `__la_symbol_ptr`。
3. 在 Ghidra Symbol Tree -> Imports 里找到 `_printf`。

### 任务 5.3：查看动态库依赖

```bash
otool -L hello_arm64
```

在 Ghidra 里哪里可以看到这些依赖？（通常不直接显示，但 Imports 里的符号会说明来自哪个 dylib。）

---

## Day 6：分析一个 macOS 原生程序

### 任务 6.1：选择目标

选择一个 macOS 自带的小命令行工具，例如：

```bash
which true
file /bin/true
```

或自己写的一个稍微复杂的 macOS 程序。

### 任务 6.2：分析要求

1. 导入 Ghidra。
2. 确认 Language 是 `AARCH64:LE:64:AppleSilicon`。
3. 找到 `_main`。
4. 识别至少 5 个函数调用。
5. 对 3 个函数进行重命名和签名修复。
6. 找到至少 2 个字符串常量，并通过 Xrefs 定位使用点。

### 任务 6.3：对比 x86-64 版本（可选）

如果你有 Rosetta 程序，可以安装 x86-64 版本分析并对比：

```bash
arch -x86_64 clang -O0 -o hello_x86 hello.c
```

---

## Day 7：综合练习与自查

### 任务 7.1：写一个 ARM64 特定程序

写程序 `arm_challenge.c`：

```c
#include <stdio.h>
#include <string.h>

int check(const char *s) {
    if (strlen(s) != 6) return 0;
    if (s[0] == 'G' && s[1] == 'h' && s[2] == 'i' &&
        s[3] == 'd' && s[4] == 'r' && s[5] == 'a') {
        return 1;
    }
    return 0;
}

int main() {
    char buf[16];
    printf("Enter: ");
    scanf("%15s", buf);
    if (check(buf)) {
        printf("OK\n");
    } else {
        printf("NO\n");
    }
    return 0;
}
```

编译分析，找到密码 `Ghidra`。

### 任务 7.2：Mach-O 结构总结

画一张图或写一段文字说明：
- `__TEXT/__text` 放什么
- `__TEXT/__cstring` 放什么
- `__DATA/__data` 放什么
- `__LINKEDIT` 放什么
- Stubs 和 Lazy Pointer 如何协作

### 任务 7.3：自查清单

- [ ] 能说出 ARM64 常用寄存器用途
- [ ] 能识别 `ADRP/ADD` 和 `ADRP/LDR` 地址加载模式
- [ ] 能分析 ARM64 函数序言和栈帧
- [ ] 理解 Mach-O 的 Segment/Section 结构
- [ ] 会用 `otool -h/-l/-L` 查看 Mach-O
- [ ] 能在 Ghidra 里正确选择 ARM64/AppleSilicon language
- [ ] 能分析 macOS 原生命令行程序的导入/导出

---

> 第六周结束后，你应该能在 Apple Silicon 上自如地分析 Mach-O 程序，不再害怕 ARM64 汇编和 ADRP 指令。
