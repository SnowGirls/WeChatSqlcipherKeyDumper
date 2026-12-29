# Ghidra 完整学习计划

> 目标：从完全不会 Ghidra，到能独立分析中等复杂度二进制、写自动化脚本、并最终能处理混淆/固件/恶意软件样本。
> 学习方式：实战驱动，边做边学，每阶段必须有可运行的二进制和具体任务。

---

## 一、前置知识（建议先补）

| 主题 | 学到什么程度 | 推荐资源 |
|---|---|---|
| **C/C++** | 能独立写 100~300 行程序，理解指针、结构体、数组、函数指针 | 《C Primer Plus》、自己写小程序编译后分析 |
| **x86-64 / ARM64 汇编基础** | 认识 mov/lea/call/ret/branch，理解栈帧、调用约定 | x86: [godbolt.org](https://godbolt.org) 看编译输出；ARM64: 苹果文档或 AArch64 手册 |
| **操作系统基础** | ELF/Mach-O/PE 文件结构、虚拟内存、动态链接、段/区段概念 | 《程序员的自我修养》（链接、装载与库） |
| **Python/Java** | Ghidra 脚本主要用 Java/JavaScript/Python | 会写基础脚本即可 |

**建议时间**：如果零基础，先花 **2~4 周** 补前置；有 C/汇编基础可直接进入 Phase 1。

---

## 二、总体时间预估

| 阶段 | 时间 | 目标 |
|---|---|---|
| Phase 1 基础操作 | 2~3 周 | 会导入、反编译、改函数名、找 main |
| Phase 2 静态分析 | 3~4 周 | 能独立分析一个中等程序的核心逻辑 |
| Phase 3 脚本自动化 | 2~3 周 | 会写 Ghidra 脚本批量处理 |
| Phase 4 高级/实战 | 6~8 周 | 能分析混淆、恶意软件样本、固件等 |
| **总计** | **3~6 个月**（每天 1~2 小时） | 达到熟练逆向工程师水平 |
| **全面精通** | **6~12 个月** | 加上 IDA Pro 对比、内核驱动、漏洞挖掘等 |

---

## 三、推荐学习资源

### 3.1 官方文档
- Ghidra Help（F1 或在 CodeBrowser 里按 F1）
  - Getting Started
  - Navigation
  - Decompiler
  - Scripting
- Ghidra 安装目录下的 `docs/` 文件夹，包含 CheatSheet 和 Tutorial

### 3.2 书籍
- 《Ghidra Software Reverse Engineering for Beginners》（A. Singh）
- 《The Ghidra Book》（Chris Eagle）
- 《Practical Reverse Engineering》（通用逆向，不只是 Ghidra）
- 《逆向工程核心原理》（韩文版译本，适合理解通用概念）

### 3.3 视频与博客
- YouTube: LiveOverflow、Gynvael Coldwind、OALabs
- 看雪论坛、吾爱破解、先知社区

### 3.4 练习平台
- [crackmes.one](https://crackmes.one)：合法性明确的 crackme
- [picoCTF](https://picoctf.org)、[CTFtime](https://ctftime.org)
- [Malware Traffic Analysis](https://malware-traffic-analysis.net)
- [FLARE-ON Challenge](https://flare-on.com)

---

## 四、分阶段学习计划

### Phase 1：Ghidra 基础（2~3 周）

**目标**：打开一个二进制文件，找到 main，看懂反编译代码，做基本符号恢复。

**知识点**：
- 创建 Project、导入文件、选择 Language/Compiler
- CodeBrowser 界面：Listing、Decompiler、Symbol Tree、Data Type Manager
- 导航：G/Ctrl+G 跳转、交叉引用（X）、函数图（Function Graph）
- 重命名函数/变量（L 键改变量名，右键函数 Rename）
- 添加注释（;）、设置函数签名
- 基本数据类型：byte/word/dword/qword、数组、字符串
- 导出/导入符号表

**练习目标**：
1. 自己写一段 C 程序，编译后导入 Ghidra，对比源代码和反编译结果。
2. 找到 `main` 函数，重命名所有局部变量，让反编译代码接近源码。

**推荐示例程序**：
- 自己写的：计算器、猜数字游戏、简单的字符串处理工具
- crackmes.one 上难度 1~2 星的 crackme

---

### Phase 2：静态分析核心（3~4 周）

**目标**：能独立分析一个没有符号表的二进制，还原其逻辑。

**知识点**：
- 调用约定（System V AMD64 ABI、ARM64 AAPCS、Windows x64）
- 栈帧分析：局部变量、参数、返回值
- 识别常见代码模式：
  - if/else、switch、for/while
  - 字符串比较、内存拷贝、加密/哈希常量
  - 虚表/C++ 类结构
- 交叉引用找调用链（who calls this?）
- 动态导入表分析（Imports/Exports）
- 识别编译器优化后的代码
- 使用 Bookmarks、Program Trees、Memory Map

**练习目标**：
1. 分析一个命令行 crackme，找到正确的 serial/key。
2. 分析一个开源小工具（如 `tree`、`wc` 的编译版本），还原主要函数名。
3. 尝试写一个解密/算法还原脚本。

**推荐示例程序**：
- crackmes.one 难度 3~4 星
- 开源 CLI 工具自己编译后 strip 掉符号再分析
- CTF Reverse 题目

---

### Phase 3：Ghidra 脚本与自动化（2~3 周）

**目标**：用脚本批量处理，提高效率。

**知识点**：
- Ghidra Scripting API（Java/Python）
- 常用对象：`currentProgram`, `currentAddress`, `getFunctionManager()`, `getSymbolTable()`
- 批量重命名、找字符串、自动化注释
- 写 Headless Analyzer 脚本（无 GUI 批量分析）
- 与外部工具联动（如 YARA、capstone、unidbg、Frida）

**练习目标**：
1. 写一个脚本，自动给所有未命名函数按 `sub_地址` 改个好记的名字。
2. 写一个脚本，批量找出所有包含特定字符串的函数。
3. 写一个 Headless 脚本，批量分析一个目录下的所有二进制。

**推荐示例**：
- 批量分析一组 IoT 固件文件
- 自动提取所有字符串并生成报告

---

### Phase 4：高级实战（6~8 周）

**目标**：能处理真实世界复杂二进制。

**知识点**：
- 混淆与反混淆：控制流平坦化、OLLVM、虚拟机保护
- 壳与脱壳：UPX、自定义打包器
- 恶意软件分析：C2 通信、持久化、payload 提取
- 固件逆向：加载基址、ARM/MIPS 架构、外设寄存器
- 内核/驱动分析（可选，难度高）
- 与动态调试联动（GDB + Ghidra 插件如 Ghidrathon、SRE）

**练习目标**：
1. 分析一个真实恶意软件样本（在隔离环境）。
2. 逆向一个 Android Native Library（.so）。
3. 分析一个 IoT 固件，找到后门或硬编码凭证。
4. 尝试复现一个 CVE 的漏洞函数。

**推荐示例**：
- FLARE-ON 历年题目
- picoCTF 高难度 Reverse
- 自己手机上的某个 App 的 native so（仅用于学习，不要分发）
- 公开固件镜像（如路由器固件）

---

## 五、每周安排示例

假设每天 1~1.5 小时：

| 周次 | 主题 | 具体任务 |
|---|---|---|
| 1 | 环境 + 第一个程序 | 安装 Ghidra，导入 hello world，找到 main，对比源码 |
| 2 | 基础导航 | 学习交叉引用、函数图、重命名、注释 |
| 3 | 数据类型 | 结构体、数组、字符串识别、Type Manager |
| 4 | 调用约定 | 分析 x86-64 函数参数和返回值 |
| 5 | 控制流 | 还原 if/for/switch，练习 crackme |
| 6 | ARM64/Mach-O | 分析 macOS 上的 ARM64 二进制 |
| 7 | 加密识别 | 找 AES/MD5/RC4 常量，还原算法 |
| 8 | 脚本入门 | 写 Java/Python 脚本批量处理 |
| 9 | Headless | 批量分析多个文件 |
| 10~12 | 综合实战 | 选一个 CTF 或 crackme 从头到尾做完 |
| 13~16 | 高级主题 | 混淆、固件、恶意软件（选 1~2 个方向深入） |

---

## 六、示例 APP / 程序推荐（按难度）

| 难度 | 目标 | 说明 |
|---|---|---|
| ⭐ | 自己写的 C 小程序 | 最可控，对比源码学习 |
| ⭐⭐ | crackmes.one 1~2 星 | 找密码、serial |
| ⭐⭐⭐ | picoCTF Reverse 中等题 | 算法还原 |
| ⭐⭐⭐⭐ | FLARE-ON 5~8 题 | 真实恶意软件风格 |
| ⭐⭐⭐⭐⭐ | IoT 固件 / Android so | 需要 ARM/MIPS 知识 |

---

## 七、学习建议

1. **一定要自己写程序再反编译**：这是理解编译器行为最快的方式。
2. **多对比源码和反编译**：用 godbolt.org 看不同优化级别下的汇编。
3. **做笔记**：每个分析的样本都要写报告，记录函数功能、算法、关键地址。
4. **不要跳过汇编**：即使反编译很强，遇到混淆/错误时还得看汇编。
5. **加入社区**：Reddit r/ReverseEngineering、看雪论坛、吾爱破解。

---

## 八、配套文档

- `02-第一周任务清单.md`：第一周具体可执行任务，包括代码、编译命令、Ghidra 操作步骤。
