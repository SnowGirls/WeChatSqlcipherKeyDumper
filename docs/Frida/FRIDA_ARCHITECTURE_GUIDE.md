# Frida 源码架构与原理深度学习手册

> 本文基于 `https://github.com/frida` 组织下 clone 到 `/Users/XPENG/Workspaces/Frida/` 的核心仓库源码整理。
> 目标：**从 Host 端命令行一路读到 Target 进程内的机器码**，把 Frida 每一层"为什么这样设计、代码里怎么写"讲清楚。
> 阅读方式：每个模块都按「它解决什么问题 → 关键数据结构 → 源码调用链 → 通俗类比 → 可运行的代码示例」展开。你可以顺序读，也可以当成手册按需查。

---

## 目录

1. [Frida 是什么：全景与术语](#一frida-是什么全景与术语)
2. [仓库总览：每个仓库到底装了什么](#二仓库总览每个仓库到底装了什么)
3. [整体架构：从 Host 到 Target 的完整链路](#三整体架构从-host-到-target-的完整链路)
4. [frida-core 深度篇：设备、会话、脚本](#四frida-core-深度篇设备会话脚本)
5. [frida-gum 深度篇：Interceptor 与 Stalker](#五frida-gum-深度篇interceptor-与-stalker)
6. [GumJS 深度篇：JavaScript 如何驱动 C 引擎](#六gumjs-深度篇javascript-如何驱动-c-引擎)
7. [frida-tools 深度篇：命令行工具的实现](#七frida-tools-深度篇命令行工具的实现)
8. [frida-python 深度篇：绑定生成与消息循环](#八frida-python-深度篇绑定生成与消息循环)
9. [frida-node 深度篇：Node.js 绑定](#九frida-node-深度篇nodejs-绑定)
10. [frida-java-bridge 深度篇：Android 上的 Java Hook](#十frida-java-bridge-深度篇android-上的-java-hook)
11. [frida-objc-bridge 深度篇：Apple 平台的 Objective-C Hook](#十一frida-objc-bridge-深度篇apple-平台的-objective-c-hook)
12. [frida-swift-bridge 深度篇：Swift 运行时](#十二frida-swift-bridge-深度篇swift-运行时)
13. [frida-compile 深度篇：脚本打包](#十三frida-compile-深度篇脚本打包)
14. [releng 深度篇：构建、依赖与发布](#十四releng-深度篇构建依赖与发布)
15. [核心机制专题](#十五核心机制专题)
16. [逆向实战：Android / iOS / macOS 完整示例](#十六逆向实战android--ios--macos-完整示例)
17. [排错手册：Hook 失败怎么办](#十七排错手册hook-失败怎么办)
18. [学习路线、调试技巧与术语表](#十八学习路线调试技巧与术语表)

---

# 一、Frida 是什么：全景与术语

## 1.1 一句话定义

Frida 是一个 **动态插桩工具包（Dynamic Instrumentation Toolkit）**：

> 在**程序运行过程中**，把一段 JavaScript（或 C）注入到目标进程里，让你能拦截函数、读写内存、追踪指令、调用任意函数，并且这些操作可以用脚本即时编写、即时生效。

关键词拆解：

| 关键词 | 含义 | 对应技术 |
|--------|------|---------|
| 动态 | 不需要重新编译、不需要重启 App | 运行时改写内存中的机器码 |
| 插桩 | 在既有代码里"插"入自己的逻辑 | Interceptor（函数级）、Stalker（指令级） |
| 工具包 | 不是单一工具，而是一整套库和 CLI | gum、core、tools、bindings |
| 脚本化 | 用 JS 描述逻辑，改完立刻生效 | GumJS（QuickJS/V8）、Bridge |

## 1.2 和传统工具的分工

| 工具 | 看什么 | 擅长 | 不擅长 |
|------|--------|------|--------|
| IDA / Ghidra | 磁盘上的文件 | 静态结构、反编译、算法还原 | 运行时才有的数据（解密后的字符串、动态加载的代码） |
| gdb / lldb | 进程寄存器与内存 | 断点、单步、崩溃分析 | 脚本化批量 Hook、跨平台移动端 |
| **Frida** | 运行中的进程 | 批量 Hook、自动化、脚本化、跨平台 | 大规模静态反编译（它不做这个） |

Frida 的定位是"**运行时的放大镜 + 遥控器**"：既能看到程序在干什么，也能改变它干什么。

## 1.3 核心术语表（先混个脸熟）

这些词在后面的源码里会反复出现，建议先建立直觉：

| 术语 | 通俗解释 | 源码中的对应物 |
|------|---------|---------------|
| **Host** | 你运行 frida 命令的电脑 | frida-python / frida-tools / frida-node |
| **Target** | 被分析的进程（手机上的 App 或本机进程） | 目标进程地址空间 |
| **Agent** | 注入到 Target 里的"间谍模块"（一个动态库） | `frida-core/lib/agent/`，产物 `frida-agent.so/.dylib/.dll` |
| **Server** | 手机上的守护进程，负责接收命令并注入 Agent | `frida-core/server/`，产物 `frida-server` |
| **Gadget** | 嵌入 App 里的 Agent（不需要 root/越狱） | `frida-core/lib/gadget/`，产物 `libfrida-gadget.so` |
| **Session** | 一次"附加连接"，从 attach 到 detach | `frida-core/src/frida.vala` 的 `Session` 类 |
| **Script** | 一段在 Agent 里运行的 JS 及其生命周期 | `Script` 类 + GumJS 的 `GumScript` |
| **RPC** | 让 Host 调用 Target 里 JS 函数（或反过来）的机制 | `frida:rpc` 消息协议 |
| **Interceptor** | 函数级 Hook 引擎 | `guminterceptor.c` |
| **Stalker** | 指令级追踪引擎（动态二进制翻译） | `gumstalker.c` |
| **GumJS** | 把 gum 的 C API 暴露成 JS 的绑定层 | `bindings/gumjs/` |
| **Bridge** | 让 JS 直接操作 Java/ObjC/Swift 运行时的纯 JS 库 | `frida-java-bridge` 等 |
| **Payload** | 注入时那段"引导代码"（负责 dlopen agent） | `frida-core/lib/payload/` |

## 1.4 技术栈一览

| 层 | 语言 | 原因 |
|----|------|------|
| 内核引擎 gum | C | 需要直接操作机器码、寄存器、内存保护，零依赖、体积小 |
| 控制层 core | Vala（编译成 C） | 想用 GObject 生态（GLib/GIO）又不想手写大量样板 C；Vala 语法接近 C#，编译产物是纯 C |
| 脚本运行时 | C + JS | QuickJS/V8 嵌入，runtime 部分用 JS 写（`bindings/gumjs/runtime/*.js`） |
| 平台桥接 | 纯 JavaScript/TypeScript | 直接在目标进程内用 Frida 自己的 JS API 去解析 ART/libobjc 结构 |
| CLI 工具 | Python | 开发快、生态好，通过 frida-python 调 frida-core |
| 语言绑定 | 自动生成 | 从 frida-core 的 API 描述生成 Python/Node/Swift/.NET 的胶水代码 |
| 构建 | Meson + Python | 跨平台、可交叉编译到 Android/iOS |

## 1.5 架构分层图（带进程边界）

```
┌─────────────────────────────── Host 机器 ───────────────────────────────┐
│                                                                         │
│  frida CLI / frida-trace / 你的 Python 脚本 / Node 服务                   │
│        │                                                                │
│        ▼                                                                │
│  frida-tools (Python)  ──►  frida-python  ──►  frida-core (libfrida-core)│
│                                   │                                     │
│                                   ▼                                     │
│                        DeviceManager → Device → Session → Script        │
│                                   │                                     │
│                        通信后端: adb / usbmuxd / TCP socket / pipe       │
└───────────────────────────────────┼─────────────────────────────────────┘
                                    │  USB / 网络 / 本地管道
┌───────────────────────────────────▼─────────────────────────────────────┐
│                          Target 设备（手机/本机）                         │
│                                                                         │
│  frida-server（root 守护进程） 或 frida-gadget（嵌在 App 内）             │
│        │  ptrace / task_for_pid / CreateRemoteThread 注入               │
│        ▼                                                                │
│  ┌───────────────────────── 目标进程 ──────────────────────────┐        │
│  │  frida-agent.so（被注入的动态库）                            │        │
│  │    ├── frida-gum（Interceptor/Stalker/Memory/Module）        │        │
│  │    ├── GumJS（QuickJS 运行时 + runtime/*.js）                │        │
│  │    ├── 你的 script.js                                        │        │
│  │    └── frida-java-bridge / frida-objc-bridge（按需加载）      │        │
│  └──────────────────────────────────────────────────────────────┘        │
└─────────────────────────────────────────────────────────────────────────┘
```

要点：

1. **Host 端不直接改目标内存**，所有动作都是发消息给 Target 端的 agent，由 agent 执行。
2. **agent 是"自带引擎"的**：它把 gum 和 JS 引擎一起带进目标进程，所以不依赖目标 App 用什么语言写的。
3. **server 只是"注入器 + 邮局"**：真正干活的是 agent。

## 1.6 一段脚本的运行全景

你在 Host 上执行：

```bash
frida -U -f com.example.app -l hook.js
```

`hook.js` 内容：

```javascript
Java.perform(() => {
    const Log = Java.use('android.util.Log');
    Log.d.overload('java.lang.String', 'java.lang.String').implementation = function (tag, msg) {
        console.log(`[Log.d] ${tag}: ${msg}`);
        return this.d(tag, msg);
    };
});
```

从敲下回车到打印日志，发生的事情大致是：

```
① frida-tools 解析参数 → 调用 frida-python
② frida-python 调 frida-core C API：get_device_by_type(USB)
③ frida-core 通过 adb 连接到手机上的 frida-server
④ spawn 请求 → server fork/exec App（暂停在入口）
⑤ server 把 frida-agent.so 注入 App 进程
⑥ agent 初始化 gum → 初始化 QuickJS → 加载 runtime/core.js
⑦ Host 发送 script 源码 → agent 里 eval
⑧ Java.perform 触发 frida-java-bridge 初始化：
     - 在 /proc/self/maps 里找 libart.so
     - 解析 ArtMethod 结构偏移
     - 通过 JNI 拿到 android.util.Log 类
⑨ 设置 implementation → 改写 ArtMethod 入口
⑩ App 调用 Log.d → 跳到 Frida 的替换函数 → 执行你的 JS → 打印日志
⑪ console.log 通过 send() → agent → server → Host 终端显示
```

后面每一章都会把其中一步拆开讲。

---

# 二、仓库总览：每个仓库到底装了什么

所有仓库位于 `/Users/XPENG/Workspaces/Frida/`。先看依赖关系：

```
                    ┌──────────────┐
                    │    releng    │  构建脚本/依赖/打包
                    └──────┬───────┘
                           │ 驱动
┌──────────┐      ┌────────▼────────┐      ┌──────────────┐
│ frida-gum│◄─────│   frida-core    │◄─────│ frida (主仓库)│
│  引擎    │      │  设备/会话/脚本  │      │ 聚合构建入口  │
└────┬─────┘      └────────┬────────┘      └──────────────┘
     │                     │
     │   ┌─────────────────┼──────────────────┐
     ▼   ▼                 ▼                  ▼
┌──────────────┐   ┌───────────────┐   ┌──────────────┐
│  GumJS 绑定  │   │ frida-python  │   │ frida-node   │
│ (在 gum 内)  │   │ frida-tools   │   │ frida-swift  │
└──────────────┘   │ frida-clr/qml │   │              │
                   └───────────────┘   └──────────────┘
     │
     ▼
┌─────────────────────────────────────────────┐
│ frida-java-bridge / frida-objc-bridge /     │
│ frida-swift-bridge / frida-compile          │
│ （纯 JS/TS，运行在目标进程内的 GumJS 上）    │
└─────────────────────────────────────────────┘
```

## 2.1 各仓库详解

### 2.1.1 `frida`（主仓库）

- **作用**：聚合仓库。本身代码很少，主要是 `releng/`、`subprojects/`、CI 配置和顶层 `Makefile`。
- **关键内容**：
  - `releng/`：构建工程脚本（依赖下载、Meson 配置、devkit 生成）。
  - `subprojects/`：Meson 子项目包装（把 gum/core 等作为子项目引入）。
  - `Makefile`：`make` 的入口，最终调用 `releng/meson_make.py`。
- **产物**：`frida-tools`（Python 包）、`frida-core-devkit`、`frida-gum-devkit` 等。

### 2.1.2 `frida-core`

- **作用**：Frida 的"控制平面"。管理设备、进程、会话、脚本、注入器、通信。
- **语言**：Vala + C。
- **目录**：
  - `src/frida.vala`：**最重要的文件**，定义 `DeviceManager`、`Device`、`Session`、`Script`、`Application`、`Process` 等高层 API（约 6000 行）。
  - `src/host-session-service.vala`：后端聚合（本地/Android/iOS/远程）。
  - `src/control-service.vala`：控制通道（server 端）。
  - `src/droidy/`：Android ADB 协议实现（自己实现了一套 ADB 客户端）。
  - `src/fruity/`：iOS USB 设备通信（usbmuxd/lockdown）。
  - `src/simmy/`：iOS 模拟器后端。
  - `src/darwin/`、`src/linux/`、`src/windows/`、`src/freebsd/`：各平台注入与进程控制。
  - `lib/agent/`：**frida-agent 源码**（注入到目标进程里的那个库）。
  - `lib/gadget/`：**frida-gadget 源码**。
  - `lib/payload/`：注入 payload（引导 dlopen agent 的 shellcode/loader）。
  - `lib/pipe/`：Host 与 Agent 的本地通信管道（Unix socket/命名管道）。
  - `server/`：**frida-server 源码**。
  - `inject/`：`frida-inject` 命令行注入工具。
  - `tests/`：集成测试（大量真实用法）。

### 2.1.3 `frida-gum`

- **作用**：底层插桩引擎。**整个 Frida 的核心竞争力都在这**。
- **语言**：C（依赖 GLib 的类型系统，但可裁剪）。
- **目录**：
  - `gum/guminterceptor.c`：函数 Hook。
  - `gum/gumstalker.c`：指令追踪（DBT）。
  - `gum/gummemory.c`、`gummemoryaccessmonitor.c`：内存操作与访问监控。
  - `gum/gumprocess.c`、`gummodule.c`、`gumthreadregistry.c`：进程/模块/线程。
  - `gum/gumbacktracer.c`、`gumunwindbroker.c`：栈回溯。
  - `gum/gumexceptor.c`：异常捕获（Hook 时处理非法指令等）。
  - `gum/arch-x86/`、`arch-arm/`、`arch-arm64/`、`arch-mips/`：各架构的 **Writer**（机器码生成）与 **Relocator**（指令重定位）。
  - `gum/backend-darwin/`、`backend-linux/`、`backend-windows/`、`backend-freebsd/`、`backend-qnx/`：平台后端。
  - `gum/gumelfmodule.c`、`gumdarwinmodule.c`、`gumpefile.c`：ELF/Mach-O/PE 解析。
  - `bindings/gumjs/`：JavaScript 绑定。
  - `libs/gum/heap/`、`libs/gum/prof/`：堆分析与性能分析扩展。
  - `tests/`：单元测试，**学习 API 用法的宝库**。

### 2.1.4 `frida-tools`

- **作用**：官方 CLI（`frida`、`frida-trace`、`frida-ps`、`frida-ls-devices` 等）。
- **语言**：Python。
- **关键文件**：`frida_tools/repl.py`、`tracer.py`、`applications.py`、`model.py`。

### 2.1.5 `frida-python`

- **作用**：Python 绑定。
- **语言**：Python + C 扩展（`_frida`），绑定代码由 `frida_bindgen` 生成。
- **特点**：API 与 frida-core 的 C API 几乎一一对应；`Script` 的回调在 GLib 主循环线程里执行。

### 2.1.6 `frida-node`

- **作用**：Node.js 绑定。
- **语言**：C++ 扩展 + TypeScript 生成物。
- **特点**：所有 API 都是 Promise/EventEmitter 风格；底层用 Node-API 调用 frida-core。

### 2.1.7 `frida-java-bridge`

- **作用**：在 Android 上操作 Java 运行时（ART/Dalvik/JVM）。
- **语言**：纯 JavaScript。
- **核心文件**：
  - `index.js`：`Java` 全局对象（Runtime 类）。
  - `lib/api.js`：查找并封装 ART/JVM 内部函数。
  - `lib/android.js`：ART/Dalvik 专属逻辑（**ArtMethod 改写**就在这，约 4000 行）。
  - `lib/class-factory.js`：`Java.use()` 的类包装与代理。
  - `lib/env.js`：JNIEnv 函数表偏移（**硬编码的 JNI 调用偏移**，见第 10 章）。
  - `lib/types.js`：JNI 类型映射。
  - `lib/mkdex.js`：运行时生成 DEX（用于动态创建类）。

### 2.1.8 `frida-objc-bridge`

- **作用**：在 iOS/macOS 上操作 Objective-C 运行时。
- **语言**：纯 JavaScript。
- **核心文件**：
  - `index.js`：`ObjC` 全局对象。
  - `lib/api.js`：从 `libobjc.A.dylib` 解析函数并封装（见第 11 章）。
  - `lib/fastpaths.js`：`ObjC.classes.X` 的快速路径。

### 2.1.9 `frida-swift-bridge`

- **作用**：操作 Swift 运行时（类型元数据、方法、demangle）。
- **语言**：TypeScript。
- **目录**：`lib/abi/`、`lib/reflection/`、`lib/runtime/`。

### 2.1.10 `frida-compile`

- **作用**：把 TypeScript/ESM 项目打包成单个 JS 文件，供 `frida -l` 加载。

### 2.1.11 `frida-clr` / `frida-qml` / `frida-swift`

- **作用**：.NET / Qt QML / Swift 语言绑定。
- **说明**：结构与 frida-python/node 类似，都是"绑定生成器 + 运行时胶水"。

### 2.1.12 `releng`

- **作用**：构建与发布工程。
- **关键文件**：`deps.py`（依赖清单与下载）、`meson_configure.py`（生成 Meson 配置）、`mkdevkit.py`（生成开发包）、`env_*.py`（各平台工具链环境）。

### 2.1.13 `frida-website`

- 官方文档站（Markdown/MDX）。查 API 细节最快的地方。

## 2.2 一张表总结

| 仓库 | 语言 | 运行位置 | 一句话 |
|------|------|---------|--------|
| frida | Python/Meson | 开发机 | 聚合构建入口 |
| frida-core | Vala/C | Host + Target | 设备/会话/脚本/注入/通信 |
| frida-gum | C | Target | Hook、追踪、内存、模块 |
| GumJS（在 gum 内） | C + JS | Target | JS ↔ C 的桥 |
| frida-tools | Python | Host | 命令行 |
| frida-python | Python/C | Host | Python 绑定 |
| frida-node | C++/TS | Host | Node.js 绑定 |
| frida-java-bridge | JS | Target | Java/ART 操作 |
| frida-objc-bridge | JS | Target | ObjC 操作 |
| frida-swift-bridge | TS | Target | Swift 操作 |
| frida-compile | TS | 开发机 | 脚本打包 |
| releng | Python | 开发机 | 构建发布 |

> 关于 `frida-gadget` / `frida-server` 独立仓库：它们的源码就在 `frida-core/lib/gadget/` 和 `frida-core/server/`，本文直接基于这些源码讲解。

---

# 三、整体架构：从 Host 到 Target 的完整链路

## 3.1 完整调用链（以 attach 已运行进程为例）

```python
import frida
session = frida.get_usb_device().attach("com.example.app")
script = session.create_script("console.log('hi');")
script.load()
```

把它拆成 12 步，并标注源码位置：

| 步骤 | 发生位置 | 做了什么 | 源码 |
|------|---------|---------|------|
| 1 | Host | `get_usb_device()` 遍历 DeviceManager 的设备列表 | `frida-python` → frida-core `DeviceManager` |
| 2 | Host | 找到 USB 设备对应的 `Device` | `src/frida.vala` |
| 3 | Host | `attach(name)` → `Device.attach` → 找到 pid | `src/frida.vala` |
| 4 | Host | 与 frida-server 建立控制通道（TCP over adb forward） | `src/droidy/` |
| 5 | Host | 发送 `attach` 控制命令（含 pid） | `control-service.vala` |
| 6 | Target | server 收到命令，选择注入方式（ptrace 等） | `src/linux/` / `src/darwin/` |
| 7 | Target | 把 `frida-agent.so` 注入目标进程 | `lib/payload/` |
| 8 | Target | agent 启动：初始化 gum，建立与 server 的管道 | `lib/agent/agent.vala` |
| 9 | Host/Target | 建立 AgentSession（脚本管理、消息转发） | `lib/base/session.vala` |
| 10 | Host | `create_script` 发送源码 | `src/frida.vala` → `agent.create_script` |
| 11 | Target | GumJS 创建 `GumScript`，编译并执行 JS | `gumquickscript.c` |
| 12 | Target→Host | `console.log` → `send()` → 管道 → server → Host 回调 | `runtime/core.js`、`message-dispatcher.js` |

> 注意：第 1~4 步里，Host 与手机上的 **server** 通信；第 5 步之后，server 只做"转发"，真正执行的是 **agent**。

## 3.2 三种部署模式

### 模式 A：frida-server（最常用）

```
手机（已 root / 越狱）
  └─ frida-server 常驻进程（root 权限）
       └─ 收到 attach 请求 → ptrace/task_for_pid → 注入 agent
```

- 优点：无需改 App；可以 attach 任意进程；支持 spawn。
- 缺点：需要 root/越狱；Android 上 server 二进制要匹配架构；iOS 上需要签名。
- 启动示例：

```bash
adb push frida-server /data/local/tmp/
adb shell "chmod 755 /data/local/tmp/frida-server"
adb shell "/data/local/tmp/frida-server &"
```

### 模式 B：frida-gadget（免 root/免越狱）

把 `libfrida-gadget.so` 塞进 App，App 启动时自己把 Frida 加载进来：

```
App 进程
  └─ libfrida-gadget.so（随 App 启动加载）
       └─ 读取配置文件 → 监听端口 / 直接加载脚本 → 运行 agent
```

- 优点：不需要 root；可用于重打包、企业内测、CTF。
- 缺点：需要修改 App 包；只能分析"被改过的 App"。
- 常见配置（`libfrida-gadget.config` 或 `frida-gadget.config`）：

```json
{
  "interaction": {
    "type": "listen",
    "address": "127.0.0.1",
    "port": 27042,
    "on_load": "wait"
  }
}
```

### 模式 C：本地注入（macOS/Windows/Linux）

```bash
frida -p 1234 -l hook.js        # 附加本机 pid
frida -f /path/to/binary -l hook.js   # 启动本机程序
```

Host 直接通过本地管道与 agent 通信，不需要 server。

### 三种模式对比

| 维度 | server | gadget | local |
|------|--------|--------|-------|
| 需要 root/越狱 | 是 | 否 | 视权限 |
| 需要改 App | 否 | 是 | 否 |
| 支持 spawn | 是 | 否（App 自己启动） | 是 |
| 通信方式 | USB/TCP | TCP/脚本 | 本地 pipe |
| 典型场景 | 手机逆向 | 免越狱 Hook | 桌面分析 |

## 3.3 目标进程内的布局

agent 注入后，目标进程地址空间大致多出这些区域：

```
┌────────────────────── 目标进程地址空间 ──────────────────────┐
│ [App 自己的代码段/数据段/堆/栈]                               │
│                                                              │
│ [frida-agent.so]        ← 注入的动态库（含 gum + QuickJS）    │
│   ├─ .text: gum 引擎、JS 引擎、桥接代码                        │
│   ├─ .data: 全局状态（Interceptor 表、Stalker 缓存）           │
│   └─ 匿名可执行内存: Stalker 翻译出的代码、trampoline          │
│                                                              │
│ [JS 堆]                 ← QuickJS 对象、你的脚本闭包           │
│ [通信缓冲区]             ← 与 server 的管道共享内存            │
└──────────────────────────────────────────────────────────────┘
```

几个容易忽略的点：

1. **agent 的代码本身也会被 Hook**：所以 Interceptor 需要"忽略自己线程"的机制，防止递归。
2. **Stalker 会分配新的可执行内存**：iOS 上受 W^X/JIT 限制，需要特殊处理（见 5.4.7）。
3. **JS 对象不能跨线程随便用**：GumJS 有"JS 锁"，只有拿到锁的线程能执行 JS。

## 3.4 通信链路与消息格式

### 3.4.1 物理链路

| 场景 | Host 侧 | Target 侧 |
|------|---------|-----------|
| Android USB | adb forward tcp:port → 手机 | frida-server 监听 TCP |
| iOS USB | usbmuxd + lockdown | frida-server 监听 unix socket |
| 远程 | TCP | frida-server `-l 0.0.0.0:27042` |
| 本地 | UNIX socket / 命名管道 | agent 直接监听 |

### 3.4.2 消息信封

脚本层看到的 `send()` 消息，经过序列化后长这样（JSON）：

```json
{
  "type": "send",
  "payload": ["frida:rpc", "a1b2c3", "ok", 42]
}
```

- `type`：`send`（普通消息）或 `error`（脚本异常）。
- `payload`：任意 JSON。RPC 消息是一个数组，第一项固定为字符串 `"frida:rpc"`。
- 二进制数据（`ArrayBuffer`）不放进 JSON，而是走**旁路**（同一帧的 data 字段）。

RPC 消息的完整格式（源码 `lib/base/rpc.vala` 与 `runtime/message-dispatcher.js` 完全对应）：

```
请求: ["frida:rpc", <uuid>, "call", <method>, [args...]]
响应: ["frida:rpc", <uuid>, "ok", <result>, ...]
错误: ["frida:rpc", <uuid>, "error", <message>, [name, stack, value]]
列出: ["frida:rpc", <uuid>, "list"]  →  ["frida:rpc", <uuid>, "ok", ["method1", ...]]
```

## 3.5 脚本生命周期

```
create_script(source)  → 脚本对象（未执行）
        │
        ▼ load()
   agent 里 eval 源码 → 顶层代码执行（通常注册 Hook）
        │
        ├── send() / console.log() 持续输出
        ├── rpc.exports 暴露函数供 Host 调用
        │
        ▼ unload()
   释放脚本、还原 Hook（若脚本自行清理）
        │
        └── eternalize()（可选）
             让脚本在 session detach 后仍驻留（用于 persist）
```

`eternalize` 的实现：把脚本状态"搬"到一个不被卸载的 agent 容器里（`AgentContainer`），后续即使 Host 断开，Hook 仍然生效。这也是很多"持久化 Hook"工具的原理。

## 3.6 两类通道

| 通道 | 方向 | 用途 | 实现 |
|------|------|------|------|
| 控制通道 | Host → server | attach/spawn/kill/枚举 | frida-core 控制协议（GVariant/JSON） |
| 脚本通道 | Host ↔ agent | send/recv/rpc | 管道上的 JSON + 二进制旁路 |

理解这一点很重要：**`frida-server` 不执行你的 JS**。它只负责把 agent 送进进程、把消息转发出去。JS 永远在目标进程里跑。

---

# 四、frida-core 深度篇：设备、会话、脚本

本章按"对象 → 状态机 → 源码"的顺序讲。所有引用以 `frida-core/src/frida.vala` 为准（行号会随版本变化，以函数名为准）。

## 4.1 源码地图

```
frida-core/
├── src/
│   ├── frida.vala                # 高层 API（6000+ 行）
│   ├── host-session-service.vala # 后端聚合
│   ├── control-service.vala      # 控制服务（server 侧）
│   ├── agent-container.vala      # 脚本容器（eternalize 相关）
│   ├── portal-service.vala       # 跨设备 portal（进阶）
│   ├── droidy/                   # Android ADB 客户端
│   ├── fruity/                   # iOS USB（usbmuxd/lockdown）
│   ├── simmy/                    # iOS 模拟器
│   ├── darwin/ linux/ windows/ freebsd/ qnx/ prospero/
│   ├── barebone/                 # 裸机/QEMU 后端
│   └── socket/                   # 纯 socket 后端
├── lib/
│   ├── agent/                    # frida-agent（注入进程内的库）
│   ├── gadget/                   # frida-gadget
│   ├── payload/                  # 注入 payload
│   ├── base/                     # 公共基础（RPC、pipe、session 胶水）
│   └── pipe/
├── server/                       # frida-server
├── inject/                       # frida-inject
├── tools/                        # 辅助工具
└── tests/                        # 集成测试
```

## 4.2 Vala 速览（读懂 frida-core 的最低要求）

Vala 是"带 GObject 语法的 C"：编译后就是 C + GObject。你只需要认识：

```vala
public sealed class Device : Object {          // 继承 GObject
    public string id { get; }                  // 只读属性
    public DeviceType type { get; }

    public signal void detached ();            // 信号（类似事件）

    public async Session attach (uint pid, Cancellable? cancellable = null)
        throws Error, IOError;                 // async = 协程，编译成回调状态机
}
```

对照关系：

| Vala | C |
|------|---|
| `class` | `struct` + `GObjectClass` |
| `signal` | `g_signal_new` |
| `async` | 回调 + `GAsyncResult` |
| `yield` | 注册回调后挂起 |
| `string` | `gchar *`（引用计数/拷贝语义由编译器处理） |

所以你在 Python/Node 里看到的 `script.on('message', ...)`，底层就是 `g_signal_connect(script, "message", ...)`。

## 4.3 DeviceManager：设备路由器

### 4.3.1 它是什么

`DeviceManager` 是"所有可能设备的集合"。构造时创建一个 `HostSessionService`，后者把多个 **backend** 注册进来：

```vala
// src/host-session-service.vala（简化）
public HostSessionService.with_default_backends () {
    add_local_backends ();     // 本机
    add_nonlocal_backends ();  // USB / 网络
}

private void add_local_backends () {
    add_backend (new WindowsHostSessionBackend ());   // Windows
    add_backend (new DarwinHostSessionBackend ());    // macOS
    add_backend (new LinuxHostSessionBackend ());     // Linux
    add_backend (new FreebsdHostSessionBackend ());
    add_backend (new QnxHostSessionBackend ());
}

private void add_nonlocal_backends () {
    add_backend (new SimmyHostSessionBackend ());     // iOS 模拟器
    add_backend (new FruityHostSessionBackend ());    // iOS USB
    add_backend (new DroidyHostSessionBackend ());    // Android ADB
    add_backend (new SocketHostSessionBackend ());    // 远程 TCP
}
```

### 4.3.2 枚举设备的实现思路

```
enumerate_devices()
  → 遍历所有 backend
      → 每个 backend 异步枚举自己负责的设备
          → 汇总成 Device 列表
```

这解释了为什么 `frida-ls-devices` 有时会"卡一下"：它在等所有 backend 的超时（USB 设备扫描、模拟器探测等）。

### 4.3.3 设备类型

```vala
public enum DeviceType {
    LOCAL,   // 本机
    REMOTE,  // 远程 frida-server
    USB      // USB 连接的手机
}
```

`DeviceType` 由 backend 上报的 `HostSessionProviderKind` 映射而来（`frida.vala` 中 `get_type()` 的实现）。

### 4.3.4 通俗类比

`DeviceManager` = 手机上的"蓝牙设置页"：
- 它知道有几种连接方式（backend）
- 它负责"扫描附近设备"
- 它维护"已配对设备"列表
- 设备上下线时发信号通知界面

## 4.4 Device：一台设备

### 4.4.1 核心能力

| 方法 | 作用 | 底层 |
|------|------|------|
| `enumerate_processes()` | 列出进程 | server 的 `enumerate_processes` |
| `enumerate_applications()` | 列出已安装/运行 App | Android 查 PackageManager；iOS 查 frontmost app |
| `attach(pid_or_name)` | 附加 | server 注入 agent |
| `spawn(program, argv, envp, ...)` | 启动并暂停 | 平台 spawn API |
| `resume(pid)` | 恢复运行 | 发送 SIGCONT / 对应平台调用 |
| `kill(pid)` | 杀进程 | SIGKILL / TerminateProcess |
| `enable_spawn_gating()` | 拦截后续 spawn | 平台 hook（见 4.9） |
| `inject_library_file()` | 注入任意库 | 注入器 |

### 4.4.2 attach vs spawn

```
attach(pid):
    目标已在运行
    → server 找到进程
    → 注入 agent
    → 建立 AgentSession
    → 立刻可用

spawn(program):
    目标未运行
    → server 创建进程但暂停在入口（exec 后、main 前）
    → 注入 agent
    → 建立 AgentSession
    → Host 可以在这时加载脚本
    → Host 调用 resume(pid) → 进程继续跑
```

`spawn` 的价值：**在 App 的反调试/加固代码运行之前**就把 Hook 装上。这是 Android 逆向的标准套路：

```javascript
// 在 spawn 暂停阶段加载的脚本
Interceptor.attach(Module.findExportByName(null, 'open'), { ... });
```

### 4.4.3 spawn gating

调用 `device.enable_spawn_gating()` 后，server 会 hook 平台的进程创建路径（如 `posix_spawn`），凡是新进程都被暂停并**上报给 Host**：

```python
device.on('spawn-added', lambda spawn: print('spawned:', spawn))
```

适合"自动跟进 App 拉起的子进程"这类场景。

## 4.5 Session：一次会话

### 4.5.1 状态机

```
        attach/spawn
             │
             ▼
     ┌───────────────┐   create_script   ┌──────────┐
     │   Session     │ ────────────────► │ Script 1 │
     │ (agent 连接)   │                   ├──────────┤
     │               │ ────────────────► │ Script 2 │
     └───────┬───────┘                   └──────────┘
             │ detach / 进程退出
             ▼
          销毁（所有脚本卸载）
```

一个 Session 可以加载**多个** Script，它们共享同一个 agent 进程，但各自有独立的 JS 全局环境？——**不是**。GumJS 里每个 Script 拥有独立的 `GumScript` 实例和独立的 QuickJS context，但共用同一套 gum 引擎状态（Interceptor 表、Stalker 实例）。这带来一个重要后果：

> 两个脚本 Hook 同一个函数时，它们会**同时**被调用；`Interceptor.replace` 是全局的，后者覆盖前者。

### 4.5.2 Session 里有什么

```vala
public sealed class Session : Object, AgentMessageSink {
    public signal void detached (string reason, Crash? crash);
    public signal void message (string json, Bytes? data);

    public async Script create_script (string source, ScriptOptions? options = null, ...);
    public async Script create_script_from_bytes (Bytes bytes, ...);
    public async void resume ();
    public async void detach ();
    public async void enable_child_gating ();
    public async void disable_child_gating ();
    public async void join_portal (...);   // 跨 session 通信
}
```

### 4.5.3 detach 时发生什么

1. Host 发送 detach。
2. agent 卸载所有 Script（除非 `eternalize` 过）。
3. agent 尝试还原 Interceptor 的补丁、停止 Stalker。
4. agent 的通信线程退出，管道关闭。
5. server 清除注入状态。
6. Host 收到 `detached` 信号。

> 现实中经常"还原不干净"：如果脚本 Hook 了内存分配器，卸载过程可能崩溃。这也是为什么要写 `try/finally` 和 `Script.unbind`。

## 4.6 Script：一段 JS 的生命周期

### 4.6.1 关键 API（Host 侧）

```vala
public sealed class Script : Object {
    public signal void message (string message, Bytes? data);
    public signal void destroyed ();

    public async void load (Cancellable? cancellable = null);
    public async void unload (Cancellable? cancellable = null);
    public async void eternalize (Cancellable? cancellable = null);

    public void post (string json, Bytes? data = null);  // Host → agent 自定义消息
    public RpcClient rpc;                                 // 见 4.7
}
```

在 Python 里对应：

```python
script = session.create_script(source, name="hook")
script.on('message', on_message)
script.load()
script.post({'type': 'ping'})
script.exports_sync.my_method(1, 2)   # 同步 RPC（内部仍是异步）
script.eternalize()
```

### 4.6.2 ScriptOptions

`create_script` 支持一些选项（不同版本略有差异）：

| 选项 | 含义 |
|------|------|
| `name` | 脚本名（`frida-trace` 生成的 handler 会用到） |
| `snapshot` | V8 快照（加速启动，QuickJS 下无效） |
| `runtime` | 指定 JS 运行时（`qjs` / `v8`） |
| `source` | 源码（`create_script_from_bytes` 时是字节码） |

### 4.6.3 源码侧：脚本如何被创建

Host 侧 `Session.create_script` 最终向 agent 发送一个控制请求，agent 侧（`lib/agent/agent.vala`）收到后：

```vala
// 伪代码，示意 agent.vala 中的脚本创建路径
private void create_script (string source, ScriptOptions options) {
    var script = new GumScript (source, options);   // GumJS 的 C 对象
    script.message.connect (on_script_message);     // send() → Host
    script.load ();
    scripts[id] = script;
}
```

`GumScript` 就是 `gumquickscript.c` 里的 `GumQuickScript`（QuickJS 实现）。

### 4.6.4 message 信号与错误

脚本层的 `send(payload)` 会被包装为：

```json
{"type": "send", "payload": <payload>}
```

如果脚本抛异常（顶层执行失败或异步回调失败），会收到：

```json
{"type": "error", "description": "...", "stack": "...", "fileName": "...", "lineNumber": 42}
```

Python 侧通常这样处理：

```python
def on_message(message, data):
    if message['type'] == 'error':
        print('SCRIPT ERROR:', message['stack'])
    else:
        print('MESSAGE:', message['payload'], data)
```

## 4.7 RPC：Host 与脚本的双向调用

### 4.7.1 脚本侧定义

```javascript
rpc.exports = {
    add(a, b) {
        return a + b;
    },
    readBytes(ptrValue, length) {
        return new Uint8Array(ptr(ptrValue).readByteArray(length)).buffer; // 可返回 ArrayBuffer
    },
    async slow() {
        await new Promise(r => setTimeout(r, 1000));
        return 'done';
    }
};
```

### 4.7.2 消息协议（源码级）

**Host → Agent（请求）**，由 `RpcClient.call()` 生成（`lib/base/rpc.vala`）：

```json
["frida:rpc", "<uuid>", "call", "add", [1, 2]]
```

**Agent 侧处理**（`bindings/gumjs/runtime/message-dispatcher.js`）：

```javascript
function handleRpcMessage(id, operation, params, data) {
    const exports = rpc.exports;
    if (operation === 'call') {
        const method = params[0];
        const args = params[1];
        if (!exports.hasOwnProperty(method)) {
            reply(id, 'error', "unable to find method '" + method + "'");
            return;
        }
        try {
            const result = exports[method].call(exports, ...args, data);
            if (result && typeof result.then === 'function') {
                result.then(v => reply(id, 'ok', v))
                      .catch(e => reply(id, 'error', e.message, [e.name, e.stack, e]));
            } else {
                reply(id, 'ok', result);
            }
        } catch (e) {
            reply(id, 'error', e.message, [e.name, e.stack, e]);
        }
    } else if (operation === 'list') {
        reply(id, 'ok', Object.keys(exports));
    }
}
```

**Agent → Host（响应）**：

```json
["frida:rpc", "<uuid>", "ok", 3]
```

Host 侧 `RpcClient.try_handle_message()` 解析 JSON，按 `uuid` 找到挂起的 Promise/协程，完成它。**uuid 是关联请求与响应的关键**，所以 RPC 天然支持并发：多个调用同时在途互不干扰。

### 4.7.3 双向：脚本调用 Host

脚本可以 `send()` 一条自定义消息，Host 处理后再 `script.post()` 回去。也有更高层的做法：把 Host 端包装成一个"服务"，脚本通过 `recv()` 等待响应。

```javascript
// 脚本侧
send({ type: 'need-config' });
const config = recv('config', message => message.payload).wait();
```

```python
# Host 侧
def on_message(message, data):
    if message['payload'] == {'type': 'need-config'}:
        script.post({'type': 'config', 'payload': {'debug': True}})
```

### 4.7.4 通俗类比

RPC 就像"打电话点外卖"：

- 你（Host）拨号，报一个**订单号**（uuid），说"我要 add(1,2)"。
- 店家（agent）做好后，用同一个订单号回电话："3 号订单好了，结果是 3"。
- 你可以同时下很多单，靠订单号区分。

## 4.8 HostSessionService 与各后端

### 4.8.1 本地后端

`LinuxHostSessionBackend` / `DarwinHostSessionBackend` / `WindowsHostSessionBackend` 负责：

- 枚举本机进程（`/proc`、`sysctl`、`CreateToolhelp32Snapshot`）
- 本机 attach/spawn
- 通过本地管道与 agent 通信

### 4.8.2 Android 后端（Droidy）

`src/droidy/` 是**自己实现的 ADB 协议客户端**（不依赖 adb 可执行文件）。流程：

```
DroidyClient
  → 连接 adb server (127.0.0.1:5037)
  → 枚举 devices
  → 对目标设备执行 adb forward（把手机端口映射到本地）
  → 通过 TCP 与 frida-server 通信
```

这就是为什么 `frida -U` 要求本机有 adb server 在运行（或者它能自己拉起一个）。

### 4.8.3 iOS 后端（Fruity）

`src/fruity/` 实现 usbmuxd 协议 + lockdown 服务，负责：

- 找到 USB 上的 iOS 设备
- 建立端口映射（类似 adb forward）
- 与 iOS 上的 frida-server 通信

### 4.8.4 远程后端（Socket）

`SocketHostSessionBackend` 连接 `host:port` 上的 frida-server，支持 TLS、token 认证、Origin 校验（这些都在 `server.vala` 的命令行参数里）。

### 4.8.5 模拟器后端（Simmy）

直接与本机 iOS Simulator 进程通信（模拟器共享 Host 文件系统，注入更简单）。

## 4.9 frida-server 启动流程

`server/server.vala` 的 `main()` 做这些事：

1. 解析命令行：
   - `-l/--listen` 监听地址（默认 `127.0.0.1:27042`）
   - `--certificate` / `--token` / `--origin`：TLS 与认证
   - `-D/--daemonize`：后台化（非 Windows）
   - `--policy-softener`：iOS 策略软化（越狱环境兼容）
   - `-P/--disable-preload`：禁用预加载优化
2. 初始化 `Frida.Server.Application`。
3. 启动 `ControlService`（监听控制连接）。
4. 处理请求：enumerate/attach/spawn/kill/inject。
5. 对每个 attach：调用平台注入器加载 agent，然后建立 `AgentSession` 转发消息。

关键理解：**server 与 agent 之间还有一层本地协议**（`lib/base/session.vala` + `lib/pipe/`），Host 的控制消息和脚本消息都在这条链路上复用。

## 4.10 frida-gadget

### 4.10.1 它是什么

`lib/gadget/gadget.vala` 编译出的动态库，被 App 加载后：

1. 解析配置（默认同目录 `libfrida-gadget.config`，或 `FridaGadget.config`）。
2. 根据 `interaction.type` 选择行为：
   - `listen`：开 TCP 端口，等待 Host 连接（像内置 server）。
   - `connect`：主动连接 Host。
   - `script`：直接加载本地脚本（`path` 或 `source`），不需要 Host。
3. 初始化 gum + GumJS，运行脚本。

### 4.10.2 典型配置

```json
{
  "interaction": {
    "type": "script",
    "path": "/data/local/tmp/hook.js",
    "on_change": "reload"
  },
  "runtime": {
    "log": {
      "level": "info",
      "file": "/data/local/tmp/gadget.log"
    }
  }
}
```

`on_change: reload` 让改完脚本后自动重载——开发体验接近 `nodemon`。

### 4.10.3 注入方式（Android 举例）

1. 解包 APK，把 `libfrida-gadget.so` 放进 `lib/arm64-v8a/`。
2. 修改 `AndroidManifest.xml` 或 smali，在 `Application.onCreate` 前 `System.loadLibrary("frida-gadget")`。
3. 重打包、签名、安装。

> 这是"免 root"路线，但也意味着**目标必须是你能改包的 App**。

## 4.11 frida-inject

`inject/frida-inject.c` 是一个独立命令行工具：把 agent 注入指定进程并执行脚本，不依赖 server。常用于：

- 嵌入式设备上没有 server
- CI 自动化
- 研究注入流程本身

用法类似：

```bash
frida-inject -p 1234 -s hook.js
```

## 4.12 进程枚举与 spawn 的平台差异

| 平台 | 枚举进程 | spawn | 暂停方式 |
|------|---------|-------|---------|
| Linux/Android | `/proc` | `fork` + `exec` + `ptrace` | 注入后停在入口，等 `resume` |
| macOS/iOS | `sysctl(KERN_PROC)` | `posix_spawn` | `POSIX_SPAWN_START_SUSPENDED` |
| Windows | `CreateToolhelp32Snapshot` | `CreateProcess(CREATE_SUSPENDED)` | 主线程挂起 |

这些差异被 `src/<platform>/` 下的后端封装，上层 API 保持一致。

## 4.13 注入器与 payload

`lib/payload/` 负责"如何让目标进程加载 agent"。以 Linux 为例：

```
payload/
  ├── frida-agent-*.so        # 预编译的 agent（按架构）
  └── 引导代码：
        1. 保存目标线程上下文
        2. mmap 一段内存
        3. 写入一小段机器码（调用 dlopen）
        4. 修改 PC 跳过去
        5. dlopen("frida-agent.so", RTLD_NOW)
        6. agent 的构造函数开始运行
        7. 恢复上下文
```

不同平台的"写内存 + 改执行流"细节见第 15 章。

---

# 五、frida-gum 深度篇：Interceptor 与 Stalker

`frida-gum` 是 Frida 的"发动机"。本章只讲最核心的两件事：**函数级 Hook（Interceptor）** 和 **指令级追踪（Stalker）**，再补充内存、模块、进程、代码生成等支撑设施。

先建立整体印象：

```
┌──────────────────────────── frida-gum ────────────────────────────┐
│                                                                   │
│  Interceptor         Stalker            Memory / Module / Process │
│  （改函数入口）      （翻译执行流）      （资源与信息）             │
│       │                  │                      │                 │
│       └──────────┬───────┴──────────────────────┘                 │
│                  ▼                                                │
│        CodeWriter / Relocator（机器码生成与搬运）                  │
│                  │                                                │
│        arch-x86 / arch-arm / arch-arm64 / arch-mips               │
│                  │                                                │
│        backend-linux / backend-darwin / backend-windows / ...     │
└───────────────────────────────────────────────────────────────────┘
```

## 5.1 源码地图

| 功能 | 文件 | 说明 |
|------|------|------|
| 函数 Hook | `gum/guminterceptor.{h,c}` | 核心中的核心 |
| Hook 上下文 | `gum/guminvocationcontext.h` | 参数/返回值/线程数据访问 |
| Hook 监听器接口 | `gum/guminvocationlistener.h` | `on_enter`/`on_leave` 虚表 |
| 指令追踪 | `gum/gumstalker.{h,c}` | 动态二进制翻译 |
| 事件定义 | `gum/gumevent.h` | `GumEvent` 联合体 |
| 事件接收 | `gum/gumeventsink.h` | 批量消费事件 |
| 内存 | `gum/gummemory.{h,c}` | 读写/分配/扫描/改保护 |
| 内存访问监控 | `gum/gummemoryaccessmonitor.{h,c}` | 硬件断点式监控 |
| 进程/线程 | `gum/gumprocess.{h,c}`、`gumthreadregistry.c` | 枚举、附加线程、TLS |
| 模块 | `gum/gummodule.c`、`gumelfmodule.c`、`gumdarwinmodule.c` | ELF/Mach-O 解析 |
| 回溯 | `gum/gumbacktracer.c`、`gumunwindbroker.c` | 栈回溯 |
| 异常 | `gum/gumexceptor.c` | 捕获并处理 Hook 引发的异常 |
| 代码生成 | `gum/arch-*/gum*writer.c` | 手写机器码 |
| 指令重定位 | `gum/arch-*/gum*relocator.c` | 搬运指令时修正相对地址 |
| 反汇编 | Capstone（第三方，`gum` 依赖） | 解析指令长度/类型 |
| 内联 C | `gum/gumcmodule.c` | 内置 TinyCC（libtcc） |
| C 模块运行时 | `libs/gum/` | 堆分析、性能分析扩展 |

### 5.1.1 为什么用 GObject 风格

Frida 的 C API 大量使用 `G_DECLARE_FINAL_TYPE`、`GObject`、信号。原因：

1. **生命周期管理**：引用计数（`g_object_ref/unref`）避免手写 free 逻辑。
2. **跨语言**：GObject Introspection 让绑定生成器能自动生成 Python/JS 绑定。
3. **线程安全边界清晰**：对象方法内部加锁，外部调用简单。

代价是内存开销略大，所以 gum 内部对热路径（Hook 调用、事件处理）做了大量优化，不走 GObject 虚表。

## 5.2 Interceptor：函数 Hook

### 5.2.1 它解决问题

给定一个函数地址 `target`，在不修改源文件的前提下：

1. 函数被调用时，先执行你的 `on_enter(args)`；
2. 你可以读/改参数；
3. 原函数执行完，执行你的 `on_leave(retval)`；
4. 你可以读/改返回值。

或者更彻底：**替换**整个函数实现（`replace`）。

### 5.2.2 三种使用方式

| 方式 | C API | JS API | 语义 |
|------|-------|--------|------|
| 监听 | `gum_interceptor_attach` | `Interceptor.attach` | 原函数照常执行，前后插入回调 |
| 替换 | `gum_interceptor_replace` | `Interceptor.replace` | 原函数被替换，可拿到原函数指针 |
| 快速替换 | `gum_interceptor_replace_fast` | （内部使用） | 更轻量，限制更多 |

### 5.2.3 关键数据结构

```c
// guminterceptor.c（简化）
struct _GumFunctionContext {
    GumInterceptor * interceptor;

    gpointer function_address;          // 被 Hook 的函数入口
    gpointer on_invoke_trampoline;      // "进入"跳板（保存上下文、调 on_enter）
    gpointer on_leave_trampoline;       // "离开"跳板（调 on_leave）
    gpointer replacement_function;      // replace 时的新函数
    gpointer replacement_data;          // 传给 replacement 的数据

    gpointer trampoline;                // 被搬走的原始指令 + 跳回原函数
    guint trampoline_size;

    GPtrArray * listener_entries;       // 所有监听者
    gboolean has_on_leave_listener;
    gboolean has_unignorable_listener;
    gint trampoline_usage_counter;
    ...
};
```

调用上下文：

```c
struct _GumInvocationContext {
    gpointer function;          // 被 Hook 的函数
    GumCpuContext * cpu_context;// 寄存器快照（可读可改）
    gint system_error;          // errno / GetLastError
    GumInvocationBackend * backend; // 内部：线程数据、调用深度等
};
```

你可以通过它做：

```c
gpointer arg0 = gum_invocation_context_get_nth_argument (ic, 0);
gum_invocation_context_replace_nth_argument (ic, 0, my_value);
gpointer ret = gum_invocation_context_get_return_value (ic);
gum_invocation_context_replace_return_value (ic, new_ret);
guint tid = gum_invocation_context_get_thread_id (ic);
guint depth = gum_invocation_context_get_depth (ic);   // 递归深度
```

### 5.2.4 attach 的完整流程

```
gum_interceptor_attach(interceptor, target, listener, options)
  │
  ├─ 查找/创建 target 的 GumFunctionContext
  │
  ├─ 反汇编 target 开头的指令（Capstone）
  │     ├─ 判断指令是否可重定位（RIP 相对、PC 相对、跳转等）
  │     ├─ 累加指令长度，直到 ≥ 跳转指令所需空间
  │     └─ 若无法安全重定位 → 返回 GUM_ATTACH_INVALID_INSTRUCTION
  │
  ├─ 分配 trampoline（可执行内存）
  │     ├─ 复制开头 N 条指令（用 Relocator 修正相对地址）
  │     ├─ 末尾写"跳回 target+N"
  │     └─ 得到 original 指针（供 replace/调试用）
  │
  ├─ 生成 on_invoke_trampoline（保存寄存器 → 调 begin_invocation）
  │
  ├─ 若需要 on_leave：生成 on_leave_trampoline
  │
  ├─ 改写 target 开头：写入跳转到 on_invoke_trampoline 的指令
  │     ├─ 近跳转（jmp rel32 / b imm26）能覆盖就用近跳转
  │     ├─ 不够就用"绝对跳转"（mov reg, imm; jmp reg 等）
  │     └─ 期间临时改内存保护（mprotect/VirtualProtect）
  │
  ├─ 刷新指令缓存（ARM 上必须）
  │
  └─ 返回 GUM_ATTACH_OK
```

几个细节：

- **为什么要复制指令**：因为入口被跳转指令覆盖了，原来的指令必须搬走执行。
- **为什么重定位麻烦**：x86 的 `call rel32`、ARM64 的 `adrp/add`、`ldr literal` 都依赖"当前指令地址"，搬走后必须修正。
- **跳转空间不够怎么办**：在函数附近分配一块"中转页"（`alloc_near`），写绝对跳转，再用近跳转从入口过去。

### 5.2.5 运行时的控制流

`Interceptor.attach` 之后，一次函数调用的实际流向：

```
调用者
  │  call target
  ▼
target 入口（已被改写）
  │  jmp on_invoke_trampoline
  ▼
on_invoke_trampoline
  │  1. 保存所有寄存器到 GumCpuContext
  │  2. 调用 _gum_function_context_begin_invocation()
  │       ├─ 重入检查（TLS guard）
  │       ├─ 压入调用栈（记录返回地址、线程、深度）
  │       ├─ 依次调用所有 listener 的 on_enter
  │       └─ 若需要 on_leave，改写"返回地址"
  │  3. 恢复寄存器
  │  4. 跳到 trampoline（执行被搬走的原指令）
  ▼
trampoline
  │  执行原函数开头的指令
  │  jmp target + N（回到原函数剩余部分）
  ▼
原函数剩余部分执行……
  │  ret
  ▼
（如果改写了返回地址）on_leave_trampoline
  │  1. 保存返回值
  │  2. 调用 _gum_function_context_end_invocation()
  │       ├─ 调用所有 listener 的 on_leave
  │       └─ 弹出调用栈
  │  3. 恢复返回值
  │  4. 跳回真正的调用者
  ▼
调用者
```

源码里最关键的几行（`guminterceptor.c`）：

```c
/* begin_invocation 中：如果需要 on_leave，就把栈上的返回地址
   换成一个"陷阱"地址，函数 ret 时会落到 on_leave_trampoline */
if (will_trap_on_leave)
{
    *caller_ret_addr = function_ctx->on_leave_trampoline;
}
```

这就是 `on_leave` 的实现原理：**不是**在原函数末尾插桩，而是**偷换返回地址**。好处是：

- 不需要找到函数的所有 `ret` 指令；
- 对多出口函数天然有效；
- 连 `longjmp` 之外的正常返回都能覆盖。

坏处是：

- 如果函数用 `longjmp`/异常跳过返回，`on_leave` 不会执行（调用栈靠 `reap_unwound` 清理）；
- 某些尾调用优化可能让返回地址不按预期出现。

### 5.2.6 递归与重入防护

一个经典事故：你 Hook 了 `malloc`，然后在 `on_enter` 里调用 `console.log`，而 `console.log` 内部又调用 `malloc` → 无限递归。

Frida 的防护措施：

1. **TLS guard**：进入 `begin_invocation` 时在 TLS 里记一个标记，若发现已在处理中，直接跳过监听器：

```c
if (gum_tls_key_get_value (gum_interceptor_guard_key) == interceptor)
{
    *next_hop = function_ctx->on_invoke_trampoline;
    goto bypass;
}
gum_tls_key_set_value (gum_interceptor_guard_key, interceptor);
```

2. **调用栈检查**：如果当前栈顶的调用是"replacement 正在调用原函数"，不再重复触发。
3. **`ignore_current_thread` / `ignore_other_threads`**：显式让某些线程绕过 Interceptor。
4. **`GUM_INVOCATION_IGNORABLE/UNIGNORABLE`**：区分"可被忽略"和"必须执行"的监听器（例如内部清理逻辑必须执行）。

对比 JS 层，Frida 的 `NativeFunction` 调用默认也会走"忽略当前线程"路径，避免自己调用自己。

### 5.2.7 线程安全与 transaction

多个线程同时执行被 Hook 的函数是常态。Interceptor 的保证：

- **读取路径无锁**：执行时只读 `listener_entries`（原子指针），不拿全局锁。
- **修改路径加锁**：attach/detach 时会拿锁，并可能暂停其他线程（取决于平台）。
- **transaction**：

```c
gum_interceptor_begin_transaction (interceptor);
// 批量 attach / replace
gum_interceptor_end_transaction (interceptor);
```

在事务期间，修改先"积攒"，结束时一次性应用，避免其他线程看到"半成品"状态。

- **flush**：当目标代码被其他工具（如另一个 Hook 框架）改写后，可调用 `gum_interceptor_flush()` 重新同步。

### 5.2.8 返回值/参数的读写语义

在 JS 里：

```javascript
Interceptor.attach(target, {
    onEnter(args) {
        // args 是 NativePointer 数组，直接读写内存
        const path = args[0].readUtf8String();
        // 修改参数指向的内容
        // args[0].writeUtf8String('/tmp/fake');
        this.path = path;           // this 是每个调用的独立上下文
        this.context.x0;            // 直接读寄存器（架构相关）
        this.returnAddress;         // 调用者地址
        this.threadId;
        this.depth;
        this.errno;                 // Linux/macOS
        this.backtrace;             // 调用栈（NativePointer[]）
    },
    onLeave(retval) {
        console.log(this.path, '->', retval);
        retval.replace(0);          // 修改返回值
    }
});
```

注意 `retval.replace()` 与 `retval.write*()` 的区别：

- `retval.replace(v)`：改的是**寄存器里的返回值**；
- `retval.writeInt(0)`：改的是**返回值指向的内存**（当返回值是指针时）。

### 5.2.9 replace 的细节

```javascript
const original = new NativeFunction(target, 'int', ['pointer']);

Interceptor.replace(target, new NativeCallback(function (p) {
    console.log('before');
    const r = original(p);     // 调原函数
    console.log('after', r);
    return r + 1;
}, 'int', ['pointer']));

// 还原
Interceptor.revert(target);
```

底层做的事：

1. 入口改写为直接跳到 `replacement`；
2. `original_function` 指向 trampoline（含被搬走的原指令 + 跳回剩余部分）；
3. `replace` 期间可通过 `gum_interceptor_get_live_replacement_invocation()` 拿到当前调用的上下文。

**replace 的坑**：

- 替换函数的签名必须与原函数**ABI 完全一致**（参数个数、浮点/整数、结构体返回方式）；
- ARM64 上注意 PAC/BTI；
- 如果原函数被多个脚本 replace，后者的 `original` 指向前者的 replacement，形成链——卸载顺序必须反着来。

### 5.2.10 失败码含义

| 返回值 | 含义 | 常见原因 |
|--------|------|---------|
| `GUM_ATTACH_OK` | 成功 | — |
| `GUM_ATTACH_INVALID_INSTRUCTION` | 入口指令无法安全重定位 | 函数太短、数据被误认成函数、ARM Thumb 指针没置位 |
| `GUM_ATTACH_WRONG_SIGNATURE` | 签名不匹配 | replace 时 ABI 不符 |
| `GUM_ATTACH_ALREADY_ATTACHED` | 重复 attach 同一 listener | 逻辑错误 |
| `GUM_ATTACH_POLICY_VIOLATION` | 平台策略禁止 | iOS 代码签名、Windows CFG/ACG |
| `GUM_ATTACH_WRONG_TYPE` | 目标类型不对 | 传了数据地址当函数 |

### 5.2.11 C 语言完整示例

```c
#include <gum/gum.h>
#include <stdio.h>

static void
on_enter (GumInvocationContext * ic, gpointer user_data)
{
    const gchar * path = gum_invocation_context_get_nth_argument (ic, 0);
    printf ("open(%s)\n", path);
}

static void
on_leave (GumInvocationContext * ic, gpointer user_data)
{
    gint fd = (gint) gum_invocation_context_get_return_value (ic);
    printf ("  -> fd=%d\n", fd);
}

int
main (void)
{
    gum_init ();

    GumInterceptor * ic = gum_interceptor_obtain ();
    GumInvocationListener * listener = gum_make_call_listener (
        on_enter, on_leave, NULL, NULL);

    gpointer open_addr = gum_module_find_export_by_name (NULL, "open");
    GumAttachReturn r = gum_interceptor_attach (ic, open_addr, listener, NULL);
    if (r != GUM_ATTACH_OK)
        fprintf (stderr, "attach failed: %d\n", r);

    /* ... 程序继续运行 ... */

    gum_interceptor_detach (ic, listener);
    g_object_unref (listener);
    g_object_unref (ic);
    return 0;
}
```

## 5.3 Stalker：指令级追踪

### 5.3.1 它解决问题

Interceptor 只能看"函数边界"。如果你想看：

- 这个函数内部走了哪个分支？
- 每一条指令执行时的寄存器是什么？
- 某个循环执行了多少次？
- 某段代码解密后到底长什么样？

就需要 Stalker。它的思路是：

> **不修改原程序，而是把原程序"搬"到一个由 Frida 控制的地方执行，在搬运过程中插入记录点。**

这就是**动态二进制翻译（Dynamic Binary Translation, DBT）**。

### 5.3.2 核心概念

| 概念 | 含义 |
|------|------|
| **ExecCtx** | 每个被 follow 的线程一个执行上下文，保存翻译缓存、事件队列等 |
| **ExecBlock** | 一个"翻译单元"，通常对应一个基本块（一段顺序执行、末尾是分支的代码） |
| **Code slab** | 存放翻译后代码的内存页，可执行 |
| **Backpatch** | 块 A 的结尾跳转原本指向"慢路径"，当块 B 被翻译出来后，把 A 的跳转直接改成指向 B |
| **Chaining** | 块与块直接相连，减少解释器开销 |
| **Trust threshold** | 一个块执行多少次后被视为"可信"，减少重复校验 |
| **Exclude** | 指定范围不翻译，直接原生执行（降低开销） |

### 5.3.3 翻译循环（伪代码）

```
follow(thread):
    保存线程上下文
    跳转到 Stalker 的入口桩

Stalker 主循环（简化）:
    while (true):
        block = lookup(current_pc)
        if block == null:
            insns = disassemble_basic_block(current_pc)
            block = translate(insns)      # 生成新代码
            install(block)                # 放入 code slab
            backpatch_predecessors(block) # 把之前指向慢路径的跳转改成指向这里

        if events_wanted:
            emit_event(block_start, ...)

        execute(block)                    # 真正执行翻译后的代码
        current_pc = block.next
```

翻译后的代码大致长这样（以"块进入 + call 事件"为例）：

```
[翻译块 prologue]
    push 所有会被破坏的寄存器
    mov  arg1, block_start
    mov  arg2, block_end
    call emit_block_event
    pop 所有寄存器

[原指令 1 的等价代码]
    ...
[原指令 2 的等价代码]
    ...

[遇到 call]
    记录 call 事件（target, 返回地址）
    jmp 目标块的入口（或慢路径）

[遇到 ret]
    记录 ret 事件
    jmp 返回地址对应的块
```

### 5.3.4 事件模型

事件类型是一个位掩码（`gumevent.h`）：

```c
enum _GumEventType {
    GUM_NOTHING  = 0,
    GUM_CALL     = 1 << 0,   // 函数调用
    GUM_RET      = 1 << 1,   // 函数返回
    GUM_EXEC     = 1 << 2,   // 执行了某条指令（粒度最细）
    GUM_BLOCK    = 1 << 3,   // 进入/离开基本块
    GUM_COMPILE  = 1 << 4,   // 某个块被编译
};
```

每种事件的结构体字段：

```c
struct _GumCallEvent {
    GumEventType type;
    gpointer location;   // call 指令地址
    gpointer target;     // 调用目标
    gint depth;          // 调用深度
};

struct _GumRetEvent {
    GumEventType type;
    gpointer location;   // ret 指令地址
    gpointer target;     // 返回到哪里
    gint depth;
};

struct _GumExecEvent { GumEventType type; gpointer location; };
struct _GumBlockEvent { GumEventType type; gpointer start, end; };
struct _GumCompileEvent { GumEventType type; gpointer start, end; };
```

JS 层的事件接收：

```javascript
Stalker.follow(Process.getCurrentThreadId(), {
    events: { call: true, ret: true, exec: false, block: false, compile: false },
    onReceive(events) {
        // events 是一个 ArrayBuffer，里面是 GumEvent 数组
        const parsed = Stalker.parse(events, { annotate: false, stringify: false });
        for (const e of parsed) {
            if (e[0] === 'call') console.log('call', e[1], '->', e[2]);
            if (e[0] === 'ret')  console.log('ret ', e[1], '->', e[2]);
        }
    }
});
```

如果只关心"谁被调用了多少次"，用 `onCallSummary` 更省内存：

```javascript
Stalker.follow(threadId, {
    events: { call: true },
    onCallSummary(summary) {
        // summary: { "0x1234abcd": 42, "0x5678ef00": 7, ... }
        for (const [target, count] of Object.entries(summary))
            console.log(target, count);
    }
});
```

### 5.3.5 transform：自定义插桩

`transform` 是 Stalker 最灵活的能力：它把"翻译器看到的指令流"暴露给你，你可以：

- 在每条指令前后插入 callout；
- 跳过某些指令（不翻译）；
- 读取指令的操作数（借助 Capstone）；
- 改变控制流（高级用法）。

```javascript
Stalker.follow(threadId, {
    transform(iterator) {
        let insn;
        while ((insn = iterator.next()) !== null) {
            if (insn.mnemonic === 'ret') {
                iterator.putCallout(ctx => {
                    console.log('returning from', ctx.pc);
                });
            }
            iterator.keep();
        }
    }
});
```

`iterator.putCallout(callback)` 的 callback 收到 `GumCpuContext`（可读改寄存器）。`iterator.keep()` 表示"这条指令正常翻译"。

### 5.3.6 性能机制

Stalker 的开销主要来自：翻译、事件记录、缓存未命中。对应的优化：

| 优化 | 作用 |
|------|------|
| 块缓存 | 同一个块只翻译一次（除非 invalidate/flush） |
| Backpatch | 块之间直接跳转，避免每次走"解释器" |
| Trust threshold | 执行足够多次后不再校验代码是否被修改 |
| Exclude | 排除系统库/加密库，减少翻译量 |
| 事件按需开启 | 只开 `call` 比全开快一个数量级 |
| `onCallSummary` | 聚合计数，避免事件洪流 |

### 5.3.7 常见坑

1. **自我修改代码**：JIT、脱壳器会改写自己的代码。Stalker 缓存了旧翻译，可能执行到"过时"的代码。解决：`Stalker.invalidate(address)` 或 `Stalker.flush()`。
2. **反调试**：有些 App 检测"代码段是否被改"或"执行地址是否在模块范围内"。Stalker 的翻译代码在匿名内存里，容易被发现。可以配合 `Stalker.exclude()` 只追踪业务代码。
3. **性能断崖**：全量 `exec` 事件会让程序慢几十倍；生产环境尽量用 `call` 或 call probe。
4. **W^X 限制**：iOS 上 JIT 需要特殊 entitlements；Frida 通过 `gum_query_rwx_support()` 探测能力，不行就退化。
5. **栈溢出**：`depth` 过深时事件量爆炸；可以设置 `queueCapacity` 或限制 follow 范围。

### 5.3.8 常用 JS 示例

**统计某个 so 里所有函数的调用次数：**

```javascript
const mod = Process.getModuleByName('libtarget.so');
const ranges = mod.enumerateRanges('r-x');

Stalker.follow(Process.getCurrentThreadId(), {
    events: { call: true },
    onCallSummary(summary) {
        for (const [addr, count] of Object.entries(summary)) {
            const p = ptr(addr);
            if (mod.base <= p && p < mod.base.add(mod.size)) {
                const sym = DebugSymbol.fromAddress(p);
                console.log(sym.name || p, count);
            }
        }
    }
});
```

**追踪单次调用的完整路径：**

```javascript
Interceptor.attach(target, {
    onEnter() {
        Stalker.follow(this.threadId, {
            events: { call: true, ret: true },
            onReceive(events) {
                for (const e of Stalker.parse(events)) {
                    const [type, from, to] = e;
                    console.log(type.padEnd(4), from, '->', to,
                        DebugSymbol.fromAddress(ptr(to)).name || '');
                }
            }
        });
    },
    onLeave() {
        Stalker.unfollow(this.threadId);
        Stalker.flush();
    }
});
```

## 5.4 Memory：内存操作

### 5.4.1 C API 速查

```c
gboolean gum_memory_read (gconstpointer address, gsize len);       // 安全读
gboolean gum_memory_write (gpointer address, const guint8 * bytes, gsize len);
gboolean gum_memory_patch_code (gpointer address, gsize size,
    GumMemoryPatchApplyFunc apply, gpointer user_data);            // 改代码专用
gpointer gum_memory_allocate (gpointer address, gsize size,
    gsize alignment, GumPageProtection prot);
gpointer gum_memory_allocate_near (const GumAddressSpec * spec, ...); // 目标附近分配
gboolean gum_memory_protect (gpointer address, gsize size, GumPageProtection prot);
void gum_memory_scan (const GumMemoryRange * range,
    const GumMatchPattern * pattern, GumMemoryScanMatchFunc func, gpointer user_data);
```

`gum_memory_patch_code` 的意义：直接 `memcpy` 到代码段可能触发保护错误或指令缓存不一致。它内部会：

1. 临时把页改成可写（必要时先改可读可写，再恢复可执行）；
2. 写入字节；
3. 刷新指令缓存（ARM）；
4. 恢复原保护。

### 5.4.2 JS 层常用 API

```javascript
// 读写
const buf = ptr(addr).readByteArray(16);
ptr(addr).writeU32(0x12345678);
const s = ptr(addr).readUtf8String();
const w = ptr(addr).readUtf16String();
const v = ptr(addr).readPointer();
ptr(addr).writePointer(ptr(0xdeadbeef));

// 分配
const mem = Memory.alloc(0x100);            // 自动管理生命周期（随脚本）
const str = Memory.allocUtf8String('hello');
const near = Memory.allocNear(target, 0x1000);

// 保护
Memory.protect(addr, size, 'rwx');

// 改代码
Memory.patchCode(addr, 16, code => {
    const w = new Arm64Writer(code, { pc: addr });
    w.putNop();
    w.flush();
});

// 扫描
Memory.scan(base, size, '41 42 ?? ?? 43', {
    onMatch(address, size) { console.log('found', address); },
    onError(reason) { console.log('error', reason); },
    onComplete() {}
});
```

### 5.4.3 扫描模式语法

| 模式 | 含义 |
|------|------|
| `41 42` | 精确匹配字节 |
| `??` | 任意单字节 |
| `41 ?? 43` | 中间任意 |
| `41 42 43 44` | 连续精确 |
| `"hello"` | 字符串（部分版本支持） |

### 5.4.4 MemoryAccessMonitor

监控某段内存"谁访问了它"：

```javascript
const monitor = MemoryAccessMonitor;
monitor.enable(range.base, range.size, {
    onAccess(details) {
        console.log('access at', details.address,
            'from', details.from, 'op', details.operation);
    }
});
```

原理：把目标页设为不可访问，触发异常，在异常处理器里记录访问者并临时放行。**只适合调试，性能极差。**

## 5.5 Module / Process / Thread

### 5.5.1 Module

```c
GArray * gum_process_enumerate_modules (void);                    // 所有模块
void gum_module_enumerate_exports (const gchar * name,
    GumFoundExportFunc func, gpointer user_data);
void gum_module_enumerate_imports (...);
void gum_module_enumerate_symbols (...);
gpointer gum_module_find_export_by_name (const gchar * module, const gchar * symbol);
```

JS 对应：

```javascript
Process.enumerateModules().forEach(m => console.log(m.name, m.base, m.size));
Module.enumerateExports('libc.so', { onMatch(e) { ... }, onComplete() {} });
Module.enumerateImports('libtarget.so', { ... });
Module.enumerateSymbols('libtarget.so', { ... });
Module.findExportByName('libtarget.so', 'JNI_OnLoad');
Module.load('libfoo.so');           // dlopen
Module.findBaseAddress('libtarget.so');
```

实现：`gumelfmodule.c` 解析 ELF 的 `.dynsym`/`.symtab`/`.dynamic`；`gumdarwinmodule.c` 解析 Mach-O 的 `LC_SYMTAB`/`LC_DYSYMTAB`/exports trie；Windows 用 PE 导出表。

### 5.5.2 Process

```javascript
Process.id;
Process.arch;              // 'arm64' / 'x64' / ...
Process.platform;          // 'darwin' / 'linux' / 'windows'
Process.pointerSize;       // 4 或 8
Process.pageSize;
Process.codeSigningPolicy; // 'optional' | 'required' | 'required-if-supported'
Process.isDebuggerAttached();

Process.enumerateThreads().forEach(t => console.log(t.id, t.state, t.context));
Process.enumerateRanges('r-x').forEach(r => console.log(r.base, r.size, r.protection));
Process.enumerateMallocRanges(...);
Process.findModuleByAddress(addr);
Process.getModuleByAddress(addr);
Process.mainModule;
Process.getCurrentThreadId();
```

### 5.5.3 Thread 与 Backtrace

```javascript
const bt = Thread.backtrace(this.context, Backtracer.ACCURATE);
console.log(bt.map(a => DebugSymbol.fromAddress(a)).join('\n'));
```

两种回溯模式：

- `ACCURATE`：基于 unwind 信息（`.eh_frame`/`.pdata`），准确但依赖调试信息；
- `FUZZY`：基于栈扫描 + 返回地址校验，不需要调试信息，但可能误报。

### 5.5.4 异常处理

```javascript
Process.setExceptionHandler(e => {
    console.log('exception at', e.address, e.type);
    console.log(e.context);
    return false;   // true 表示已处理，继续执行
});
```

内部由 `gumexceptor.c` 实现：安装信号处理器/VEH，把异常转发给 JS 回调。**注意**：不要在里面做太重的操作，且要小心自己引发的异常。

## 5.6 CodeWriter / Relocator：机器码生成器

Frida 不依赖汇编器，而是自己"手写机器码"：

```c
// ARM64 示例
GumArm64Writer * w = gum_arm64_writer_new (code);
gum_arm64_writer_put_push_reg_reg (w, ARM64_REG_X0, ARM64_REG_X1);
gum_arm64_writer_put_mov_reg_address (w, ARM64_REG_X16, target);
gum_arm64_writer_put_blr_reg (w, ARM64_REG_X16);
gum_arm64_writer_put_pop_reg_reg (w, ARM64_REG_X0, ARM64_REG_X1);
gum_arm64_writer_put_ret (w);
gum_arm64_writer_flush (w);
```

每个 Writer 提供 `put_*` 方法（对应指令），内部维护当前 PC 并处理编码。Relocator 则相反：**读取**指令并重新编码到新地址，处理相对寻址修正。

支持的架构：x86/x64、ARM/Thumb、ARM64、MIPS。这也是 Frida 能跨平台的原因之一：所有平台差异被收敛到 Writer/Relocator/Backend 三层。

## 5.7 CModule：在目标进程里编译 C

```javascript
const cm = new CModule(`
#include <gum/guminterceptor.h>

void on_enter(GumInvocationContext * ic) {
    // 高性能 Hook 逻辑
}
`);

const listener = new NativeCallback(cm.on_enter, 'void', ['pointer']);
Interceptor.attach(target, { onEnter: listener });
```

原理（`gumcmodule.c`）：

1. 内置 TinyCC（libtcc）作为编译器；
2. 把 C 源码编译成目标架构机器码；
3. 在目标进程分配可执行内存，链接符号（可以引用 gum/系统函数）；
4. 导出符号给 JS（`cm.symbol_name` 是 NativePointer）。

适用场景：

- Hook 在高频路径上，JS 太慢；
- 需要精细控制寄存器/浮点；
- 需要复用 gum 的 C API。

限制：TinyCC 不支持完整 C++，复杂项目仍需预编译成 .so 再用 `Module.load`。

---

# 六、GumJS 深度篇：JavaScript 如何驱动 C 引擎

## 6.1 它解决的问题

Gum 是 C API，但逆向工程师更想用脚本快速迭代。GumJS 把 gum 的能力包装成 JS：

```javascript
// 你写的
Interceptor.attach(Module.findExportByName(null, 'open'), { ... });

// 实际发生的（概念上）
// JS 引擎 → GumQuickInterceptor 的 C 函数 → gum_interceptor_attach()
```

## 6.2 两套运行时

| 运行时 | 目录 | 引擎 | 特点 |
|--------|------|------|------|
| QuickJS | `gumquick*.c` | QuickJS | 默认；体积小、启动快；ES2020 子集 |
| V8 | `gumv8*.c` | V8 | 功能全、性能高；体积大、内存占用高 |

`gumjs.c` 是统一门面：

```c
GumScriptBackend * gum_script_backend_obtain_qjs (void);
GumScriptBackend * gum_script_backend_obtain_v8 (void);
```

`GumScript` 是一个接口（`GumScriptInterface`），QuickJS/V8 各自实现 `load`/`unload`/`post`/`eternalize` 等方法。

## 6.3 一次 JS 调用的完整路径

以 `Process.enumerateModules()` 为例：

```
JS: Process.enumerateModules()
  │
  ▼ QuickJS 解析出全局对象 Process 的 enumerateModules 属性
GumQuickProcess 的 C 函数（gumquickprocess.c）
  │
  ├─ 分配 JS Array
  ├─ 调用 gum_process_enumerate_modules()
  │     └─ 平台后端遍历 /proc/self/maps 或 dyld 镜像列表
  ├─ 每个模块包装成 JS 对象 { name, base, size, path }
  └─ 返回 Array
```

返回值里的 `base` 是 `NativePointer` 对象，它的底层是：

```c
// 概念上
typedef struct {
    guint64 value;
} GumQuickNativePointer;
```

所有 `read*`/`write*`/`add`/`sub` 方法都是 C 函数，直接做指针运算和内存访问。

## 6.4 绑定代码是"生成"的

`bindings/gumjs/generate-bindings.py` 读取 `arch-*/gum*writer.h` 和 `gum*relocator.h`，生成：

- `gumquickwriter.c`、`gumquickrelocator.c`（QuickJS 版）
- `gumv8writer.c`、`gumv8relocator.c`（V8 版）
- `api-types.d.ts`（TypeScript 类型）
- `api-reference.md`（API 文档）

生成逻辑：解析 C 头文件里的函数声明和枚举，按命名规则映射到 JS 方法名（如 `gum_arm64_writer_put_nop` → `putNop`）。这样新增一条指令支持，只需要改 C 头文件，绑定自动更新。

## 6.5 runtime/*.js：JS 侧的标准库

GumJS 不只有 C 绑定，还有一层用 JS 写的"标准库"（`bindings/gumjs/runtime/`）：

| 文件 | 作用 |
|------|------|
| `core.js` | 定义 `rpc`、`recv`、`send`、`setTimeout`/`setInterval`、`int64`、`hexdump`、`Proxy` 兼容层等全局 |
| `console.js` | `console.log/warn/error`，内部走 `send` 或 `_send` |
| `message-dispatcher.js` | 消息队列与 RPC 分发（见 4.7） |
| `worker.js` | `Script.load` 的 worker 支持（多脚本隔离） |
| `hexdump.js` | `hexdump()` 的实现 |
| `error-handler-quickjs.js` / `-v8.js` | 未捕获异常上报 |
| `entrypoint-quickjs.js` | 启动入口：加载 core、执行用户脚本 |

`core.js` 里能看到这些关键定义：

```javascript
Object.defineProperties(globalThis, {
    rpc: { enumerable: true, value: { exports: {} } },
    recv: { enumerable: true, value: function (type, callback) { ... } },
    send: { enumerable: true, value: function (payload, data) {
        globalThis._send(JSON.stringify({ type: 'send', payload }), data || null);
    }},
    setTimeout: { ... },
    setInterval: { ... },
    int64: { ... }
});
```

`_send`、`_setTimeout`、`_waitForEvent` 等是 C 注入的原语（`_` 前缀表示内部函数）。

## 6.6 Script 的生命周期（C 侧）

```c
// gumquickscript.c（简化）
static void
gum_quick_script_load (GumScript * script, GCancellable * cancellable,
                       GAsyncReadyCallback callback, gpointer user_data)
{
    // 1. 创建 QuickJS context
    // 2. 注入 C 原语（_send、_setTimeout、NativePointer 等）
    // 3. 执行 runtime/core.js
    // 4. 执行用户源码
    // 5. 处理返回值/异常
}
```

脚本卸载时：

```c
static void
gum_quick_script_unload (GumScript * script, ...)
{
    // 1. 释放 JS context（触发弱引用回调，如 Java bridge 的 dispose）
    // 2. 停止该脚本的定时器
    // 3. 清理事件监听
}
```

`Script.bindWeak(obj, callback)` 就是注册到 JS context 的弱引用回调：

```javascript
Script.bindWeak(this, dispose);   // 脚本销毁时调用 dispose()
```

`Script.nextTick(fn)` 把 fn 排到事件循环下一轮（避免在 Hook 回调里做重活）。

## 6.7 全局对象与源码映射

| JS 全局 | C 文件 | 作用 |
|---------|--------|------|
| `Process` | `gumquickprocess.c` | 进程、线程、模块、内存范围 |
| `Module` | `gumquickmodule.c` | 模块/导出/符号 |
| `Memory` | `gumquickmemory.c` | 内存读写、扫描、分配 |
| `Interceptor` | `gumquickinterceptor.c` | 函数 Hook |
| `Stalker` | `gumquickstalker.c` | 指令追踪 |
| `Thread` | `gumquickthread.c` | 回溯、睡眠 |
| `DebugSymbol` | `gumquicksymbol.c` | 地址 → 符号 |
| `ApiResolver` | `gumquickapiresolver.c` | 按模式解析 API |
| `CModule` | `gumquickcmodule.c` | 内联 C |
| `NativePointer` | `gumquickcore.c` | 指针 |
| `NativeFunction` | `gumquickcore.c` | 调用任意函数 |
| `NativeCallback` | `gumquickcore.c` | 把 JS 函数变成 C 函数指针 |
| `SystemFunction` | `gumquickcore.c` | 调用系统调用/SysV |
| `File` | `gumquickfile.c` | 文件操作（替代被禁用的 require） |
| `Socket`/`SocketListener` | `gumquicksocket.c` | 网络 |
| `SqliteDatabase` | `gumquickdatabase.c` | SQLite |
| `Checksum` | `gumquickchecksum.c` | CRC/哈希 |
| `ObjC` / `Java` / `Swift` | 由 agent 注入的 bridge | 平台桥接（惰性加载） |

> `Java`、`ObjC` 不是 gum 内置的，而是 agent 把 `frida-java-bridge`/`frida-objc-bridge` 的 JS 代码注册为"惰性全局变量"：第一次访问 `Java` 时才执行 bridge 的初始化。这样没有用到桥接的脚本不会付出代价。

## 6.8 通信与调试辅助

- `send(payload, data)`：发消息给 Host。
- `recv([type], callback)`：接收 Host 的 `script.post()`。
- `console.log`：本质是 `send({ type: 'log', level, payload })` 的封装（不同版本实现略有差异）。
- `Script.pin()`/`unpin()`：防止脚本在回调期间被 GC。
- 异常会以 `{type:'error'}` 上报，包含 `stack`、`fileName`、`lineNumber`。

## 6.9 GumJS 的线程模型

关键规则：

1. **JS 是单线程的**。同一时刻只有一个线程能执行 JS（内部有 JS 锁）。
2. **Hook 回调可能在任意线程触发**。Frida 会把回调"调度"到 JS 线程执行；如果其他线程正持有锁，会等待。
3. **不要在 JS 回调里做长时间阻塞操作**，否则会卡住所有被 Hook 的线程。
4. `Script.nextTick`、`setTimeout` 都运行在 JS 线程的事件循环里。

这也解释了一个常见现象：在高频 Hook 里 `console.log` 会严重拖慢程序——因为每条日志都要跨线程调度 + 序列化 + 传输。

---

# 七、frida-tools 深度篇：命令行工具的实现

`frida-tools` 是一组 Python CLI，全部建立在 `frida-python` 之上。理解它有助于你：

- 知道每条命令背后调用了哪些 API；
- 自己写类似的自动化工具；
- 看懂 `frida-trace` 生成的 handler 模板。

## 7.1 目录与命令映射

```
frida-tools/frida_tools/
├── application.py      # 所有命令的基类：事件循环、设备选择、错误处理
├── reactor.py          # 把 GLib 主循环和 Python 调度结合起来
├── repl.py             # frida（交互式 REPL）
├── tracer.py           # frida-trace
├── itracer.py          # 指令级 trace（基于 Stalker）
├── stracer.py          # 系统调用 trace
├── ps.py               # frida-ps
├── lsd.py              # frida-ls-devices
├── ls.py               # frida-ls
├── kill.py             # frida-kill
├── discoverer.py       # frida-discover
├── creator.py          # frida-create
├── apk.py              # frida-apk
├── pm.py               # frida-package-manager
├── pull.py / push.py / rm.py
├── compiler.py         # frida-compile 的 Python 包装
├── model.py            # Module / Function / ModuleFunction / ObjCMethod
└── cli_formatting.py   # 表格输出
```

## 7.2 Application：所有命令的骨架

每个命令都继承 `Application`，它负责：

1. **解析公共参数**：`-U`（USB）、`-R`（远程）、`-H`（host）、`-f`（spawn）、`-n`（按名字 attach）、`-p`（pid）等。
2. **选择设备**：调用 `frida.get_usb_device()` / `get_local_device()` / `get_remote_device()`。
3. **运行事件循环**：frida-python 的回调来自 GLib 主循环，Application 用一个后台线程跑 GLib，把回调调度回 Python 主线程。
4. **统一退出**：Ctrl-C、异常、session detach 都走同一套清理逻辑。

简化后的结构：

```python
class Application:
    def run(self):
        self._device = self._select_device()
        self._start()
        try:
            self._reactor.run()   # 跑事件循环
        finally:
            self._stop()

    def _start(self):
        raise NotImplementedError

    def _stop(self):
        ...
```

## 7.3 frida（REPL）

`repl.py` 的流程：

```
1. 连接设备，attach/spawn 目标
2. 创建 Script，加载一个"空"的 runtime（提供 completion 支持）
3. 启动 prompt_toolkit 交互界面
4. 用户输入一行 JS
5. 通过 RPC 或直接 post 到脚本里 eval
6. 脚本把结果 send 回来，REPL 打印
```

常用 REPL 命令（以 `%` 开头）：

| 命令 | 作用 |
|------|------|
| `%resume` | 恢复被 spawn 暂停的进程 |
| `%reload` | 重新加载脚本 |
| `%load <file>` | 加载脚本 |
| `%unload` | 卸载脚本 |
| `%eternalize` | 持久化 |
| `%attach <pid/name>` | 切换目标 |
| `%spawn <program>` | 启动新进程 |
| `%kill` | 杀进程 |
| `%exit` | 退出 |
| `%time <expr>` | 计时执行 |

REPL 的意义：**不用反复写 Python 脚本**，直接在目标里试 API。比如：

```
[USB::com.example.app]-> Java.available
true
[USB::com.example.app]-> Process.enumerateModules().slice(0, 3)
```

## 7.4 frida-trace 的实现

### 7.4.1 整体流程

```
frida-trace -U -f com.example.app -i "open*" -i "-[NSURL *]"
  │
  ├─ 解析 -i/-x/-a/-m 等参数，生成 TraceTarget 列表
  ├─ 启动/附加进程
  ├─ 为每个 target 生成（或复用）一个 handler JS 文件
  │     放在 __handlers__/<module>/<symbol>.js
  ├─ 把所有 handler 打包进一个 agent 脚本
  ├─ Interceptor.attach（native/objc）或 Java.use（java）或 Stalker（insn）
  └─ 把 log() 的输出 send 回终端
```

### 7.4.2 生成的 handler 长什么样

Native 函数模板（`tracer.py` 中的 `_create_stub_native_handler`）：

```javascript
/*
 * Auto-generated by Frida. Please modify to match the signature of open.
 */
defineHandler({
  onEnter(log, args, state) {
    log(`open(path=${args[0]})`);
  },

  onLeave(log, retval, state) {
  }
});
```

- `log()`：把一行文本发给 frida-trace 终端（不是 `console.log`，避免与脚本日志混淆）。
- `args`：参数数组（NativePointer）。
- `state`：跨 onEnter/onLeave 保存数据（如保存路径字符串）。
- `this`：调用上下文（`this.context`、`this.threadId`、`this.returnAddress`）。

ObjC 方法模板会把 selector 拆成参数：

```javascript
defineHandler({
  onEnter(log, args, state) {
    log(`-[NSURL initWithString:](:${args[2]})`);
  },
  onLeave(log, retval, state) {}
});
```

Java 方法模板（`-j` 选项）用 `Java.use` + `overload`，并打印 JSON 化的参数。

### 7.4.3 handler 的自动生成与热更新

1. 第一次遇到某个 target，生成 stub 文件到 `__handlers__/`。
2. 用 `File` 监视文件变化（`FileMonitor`），修改后自动重载。
3. 这样你可以把 `args[0]` 改成 `args[0].readUtf8String()`，立刻看到明文参数。

这就是 `frida-trace` 最实用的地方：**自动生成"可编辑的 Hook 模板"**。

### 7.4.4 参数日志是怎么推导出来的

- Native 函数：优先读 man page（`man 2 open`），解析参数类型，生成对应的 `Memory.read*` 表达式（`char *` → `readCString()`，`int` → `toInt32()` 等）。
- ObjC 方法：从运行时类型编码推导参数下标（前两个是 `self` 和 `_cmd`）。
- Swift 方法：从 demangle 后的签名推导。
- 无法推导时：只打印地址。

## 7.5 其他工具

| 工具 | 实现要点 |
|------|---------|
| `frida-ps` | `device.enumerate_processes()` / `enumerate_applications()`，按 `-a/-i/-U` 过滤，表格输出 |
| `frida-ls-devices` | `frida.enumerate_devices()`，打印 id/name/type |
| `frida-kill` | `device.kill(pid)` |
| `frida-discover` | 扫描模块的导出/符号，启发式识别函数入口（prologue 模式） |
| `frida-create` | 生成项目模板（package.json、tsconfig、agent 脚本） |
| `frida-apk` | 解包/重打包 APK，注入 gadget |
| `frida-pm` | 调用设备包管理器（Android `pm`） |
| `itracer` | 用 Stalker 的 `exec` 事件打印每条指令（非常慢，仅调试用） |
| `stracer` | 用 Stalker 检测系统调用指令（`svc`/`syscall`），打印调用号与参数 |

## 7.6 自己写一个 frida-tools 风格的工具

```python
import frida, sys

def on_message(message, data):
    if message['type'] == 'send':
        print('[LOG]', message['payload'])
    else:
        print('[ERR]', message)

device = frida.get_usb_device()
pid = device.spawn(['com.example.app'])
session = device.attach(pid)
script = session.create_script(open('agent.js').read())
script.on('message', on_message)
script.load()
device.resume(pid)
sys.stdin.read()
```

这段代码就是 `frida-tools` 的"最小内核"。加上参数解析和格式化输出，就是一个小工具。

---

# 八、frida-python 深度篇：绑定生成与消息循环

## 8.1 它是什么

`frida-python` 提供 `import frida`。它由两部分组成：

1. **`_frida` C 扩展**：把 frida-core 的 C API 暴露给 Python。
2. **生成的 Python facade**：`DeviceManager`、`Device`、`Session`、`Script` 等类，方法名与 C API 对应。

目录里你看到的 `frida_bindgen/` 就是生成器：`loader.py` 读取 API 模型，`codegen.py` 生成代码，`assets/` 是模板。

## 8.2 绑定生成机制

```
frida-core 构建时输出 API 描述（类的属性/方法/信号）
        │
        ▼
frida_bindgen.loader 解析
        │
        ├─ 生成 C 扩展的胶水（把 C 函数包装成 Python 可调用）
        └─ 生成 Python 类（属性访问、信号连接、异步方法）
        │
        ▼
pip install frida 后得到 frida/ + _frida.so
```

这样做的好处：

- frida-core 新增 API，绑定自动跟上；
- 多个语言（Python/Node/Swift/.NET）共享同一份 API 模型；
- 减少手写绑定出错。

## 8.3 运行时结构

```
你的 Python 代码
   │  frida.get_usb_device().attach(...)
   ▼
frida/__init__.py（生成的 facade）
   │
   ▼
_frida.so（C 扩展）
   │
   ▼
libfrida-core（Vala 编译产物）
   │
   ▼
GLib 主循环 → 设备通信
```

### 8.3.1 回调在哪个线程执行

- frida-core 的回调来自 GLib 主循环。
- frida-python 用一个**后台线程**跑 GLib。
- 你的 `on_message` 被调度回 Python 主线程（由 `Reactor`/`Scheduler` 保证），所以可以直接操作 Python 状态，但**不能假设它在哪个线程**。

### 8.3.2 Script 对象

```python
script = session.create_script(source, name='hook')

script.on('message', on_message)      # 信号
script.on('destroyed', on_destroyed)

script.load()                         # 阻塞直到加载完成
script.unload()
script.eternalize()

script.post({'type': 'ping'})         # Host → agent
script.exports.foo(1, 2)              # 异步 RPC（返回 Future/awaitable）
script.exports_sync.foo(1, 2)         # 同步 RPC（阻塞）
```

`exports_sync` 内部就是"发请求 + 等响应"，底层仍是 4.7 节的 `frida:rpc` 协议。

### 8.3.3 消息类型

```python
def on_message(message, data):
    # message: dict
    # data: bytes | None（send(payload, ArrayBuffer) 时的二进制）
    if message['type'] == 'send':
        print(message['payload'])
    elif message['type'] == 'error':
        print(message['stack'])
```

## 8.4 常用模式

### 8.4.1 spawn + 在启动前 Hook

```python
pid = device.spawn(['com.example.app'])
session = device.attach(pid)
script = session.create_script(agent_js)
script.load()
device.resume(pid)          # 脚本先装好，App 才继续跑
```

### 8.4.2 等待脚本输出

```python
import threading, time

done = threading.Event()

def on_message(message, data):
    if message.get('payload') == 'ready':
        done.set()

script.on('message', on_message)
script.load()
done.wait(timeout=5)
```

### 8.4.3 异常处理

```python
try:
    session = device.attach('com.example.app')
except frida.ProcessNotFoundError:
    print('进程不存在')
except frida.PermissionDeniedError:
    print('权限不足（需要 root/越狱/server）')
except frida.ServerNotRunningError:
    print('目标上 frida-server 没跑')
```

这些异常类也是绑定生成的，继承自 `frida.Error`。

## 8.5 与 asyncio 集成

frida-python 的 `Device`/`Session`/`Script` 方法是阻塞的（同步）。在 asyncio 项目里通常：

```python
import asyncio, frida

async def main():
    loop = asyncio.get_running_loop()
    device = await loop.run_in_executor(None, frida.get_usb_device)
    session = await loop.run_in_executor(None, device.attach, 'com.example.app')
    ...

asyncio.run(main())
```

或者在回调里用 `loop.call_soon_threadsafe` 把事件转回 asyncio。

---

# 九、frida-node 深度篇：Node.js 绑定

## 9.1 结构

```
frida-node/
├── src/
│   ├── frida_bindgen/     # 生成器：C++ 胶水 + TypeScript 声明
│   ├── assets/            # 代码模板
│   ├── addon.def          # 导出符号
│   ├── addon.symbols
│   ├── tsc.py             # 调用 TypeScript 编译器
│   └── meson.build
├── examples/
├── test/
├── package.json
└── meson.build
```

## 9.2 构建产物

- 一个 `.node` 原生扩展（Node-API）。
- 一组 `.d.ts` 类型定义（编辑器补全）。
- JS 包装层（把回调风格包装成 Promise/EventEmitter）。

## 9.3 API 风格

```typescript
import { getUsbDevice } from 'frida';

const device = await getUsbDevice();
const session = await device.attach('com.example.app');
const script = await session.createScript(`
    console.log('hello from frida-node');
`);

script.message.connect((message, data) => {
    console.log(message, data);
});

await script.load();
```

与 Python 的差异：

| 维度 | Python | Node.js |
|------|--------|---------|
| 异步 | 同步 API + 后台循环 | 全部 Promise |
| 事件 | `script.on('message', cb)` | `script.message.connect(cb)` |
| RPC | `script.exports.foo()` / `exports_sync` | `script.exports.foo()` 返回 Promise |
| 类型 | 动态 | TypeScript 声明 |

## 9.4 适用场景

- Electron 应用里集成 Frida；
- 写 Web UI 控制台（把 Frida 包成服务）；
- 与现有 Node 工具链（打包、日志、数据库）集成。

---

# 十、frida-java-bridge 深度篇：Android 上的 Java Hook

这是 Android 逆向中使用频率最高的模块。它**完全用 JavaScript 写**，运行在目标进程的 GumJS 里，直接操作 ART 的内部数据结构。

## 10.1 它解决什么问题

Android 应用的大部分逻辑是 Java/Kotlin。想 Hook 这些方法，有三条路：

1. Xposed：需要 root + 框架，改的是 Java 层。
2. JVMTI agent：需要 attach，能力有限（如只能改字节码）。
3. **Frida 的 Java bridge**：直接改 ART 的 `ArtMethod` 结构，让它"变成 native 方法"，入口指向你的 JS 回调。

第三条路最灵活，也不需要重启 App。

## 10.2 初始化：找到 ART

`index.js` 的 `_tryInitialize()`：

```
1. getApi()        → 找到 libart.so/libdvm.so，解析内部符号
2. new VM(api)     → 拿到 JavaVM 指针
3. initialize(vm)  → 初始化类型系统（types.js）
4. new ClassFactory(vm, api)
```

### 10.2.1 getApi 做了什么

`lib/api.js` 大致做这些事：

- 通过 `Process.enumerateModules()` 找 `libart.so`（Android 5+）、`libdvm.so`（旧版）、或桌面 JVM 的 `libjvm.so`。
- 通过 `Module.enumerateSymbols()` 找**非导出符号**（ART 内部函数没有导出，需要解析 `.symtab` 或按特征扫描）。
- 找到的关键符号包括：
  - `JNI_GetCreatedJavaVMs`（拿到 JavaVM）
  - `art::ClassLinker::*`（类加载、方法查找）
  - `art::Thread::*`（当前线程、JNIEnv）
  - `art::gc::Heap::*`（堆遍历，用于 `Java.choose`）
  - `art::instrumentation::*`（去优化）
  - `art::Runtime::*`（运行时状态）
- 解析 `ArtMethod` 的字段偏移（不同 Android 版本布局不同）。

因为 ART 内部符号在不同版本/厂商 ROM 上差异很大，`api.js` 里有大量"按 Android 版本分支 + 按符号特征匹配"的逻辑。

### 10.2.2 JNIEnv 偏移表

`lib/env.js` 里定义了一堆常量：

```javascript
const CALL_OBJECT_METHOD_OFFSET = 34;
const CALL_BOOLEAN_METHOD_OFFSET = 37;
// ...
const GET_OBJECT_FIELD_OFFSET = 95;
const SET_INT_FIELD_OFFSET = 109;
// ...
```

为什么是数字？因为 JNIEnv 是一个**函数指针表**（`JNINativeInterface`），每个函数在表中的位置由 JNI 规范固定。bridge 直接按偏移取出函数指针并调用：

```javascript
const fn = env.handle.add(CALL_OBJECT_METHOD_OFFSET * pointerSize).readPointer();
const callObjectMethod = new NativeFunction(fn, 'pointer', ['pointer', 'pointer', 'pointer', '...']);
```

这比 `FindClass`/`GetMethodID` 逐层查找快得多，也避免了一些 ART 版本的兼容问题。

## 10.3 Java.perform：为什么必须包一层

ART 要求：**只有"已附加到 JVM 的线程"才能安全地调用 JNI**。JS 回调可能运行在任意线程（比如 Frida 的通信线程），所以需要：

```
Java.perform(fn)
  → vm.perform(fn)
      → 如果当前线程未附加：
            JavaVM->AttachCurrentThread(&env, NULL)
      → 执行 fn
      → （可选）DetachCurrentThread
```

`Java.perform` 还保证应用的主 ClassLoader 可用（这样 `Java.use('com.example.Foo')` 能找到 App 的类，而不是 boot classpath 里的类）。

更深一层：ART 的线程状态必须处于 "Runnable"，否则 GC 会挂起。`lib/android.js` 提供 `withRunnableArtThread(vm, env, fn)`，在需要遍历堆/类时使用：

```javascript
export function withRunnableArtThread(vm, env, fn) {
  // 1. 获取 art::Thread
  // 2. 保存当前状态
  // 3. 切换到 Runnable（必要时 suspend/resume）
  // 4. 执行 fn
  // 5. 恢复状态
}
```

`Java.enumerateLoadedClasses`、`Java.choose` 都走这条路径。

## 10.4 Java.use：从类名到可操作对象

```javascript
const Activity = Java.use('android.app.Activity');
```

内部步骤：

1. **找类**：通过 `ClassFactory` 的 loader（默认是 App 的 ClassLoader）调用 `FindClass`/`LoadClass`。
   - 如果类还没加载，会尝试 `ClassLoader.loadClass`。
   - 支持 `Java.classFactory.loader = dexClassLoader` 切换。
2. **包装**：为类创建一个 JS 包装对象，缓存：
   - 所有方法（含重载）与 `jmethodID`
   - 所有字段与 `jfieldID`
   - 父类、接口、构造函数
3. **方法重载**：`Activity.onResume` 是一个"重载集合"对象：
   - `Activity.onResume.overload('android.os.Bundle')` 选具体签名；
   - 不指定 overload 时，bridge 按参数个数/类型猜测（可能歧义）。
4. **实例包装**：`Java.cast(handle, Class)` 或方法返回的 jobject 会被包成 JS 对象，带 `$h`（handle）、`$className`、字段访问器。

### 10.4.1 字段访问

```javascript
const obj = Java.use('com.example.Foo').$new();
obj.someField.value = 42;          // 实例字段
SomeClass.staticField.value;       // 静态字段
obj.$className;                    // 类名
obj.$h;                            // 底层 jobject 句柄（NativePointer）
```

## 10.5 Hook 的底层：改写 ArtMethod

这是整个 bridge 最硬核的部分。源码在 `lib/android.js` 的 `ArtMethodMangler.replace()`。

### 10.5.1 ArtMethod 是什么

ART 中每个 Java 方法对应一个 `ArtMethod` 结构（C++ 对象），关键字段（不同版本偏移不同）：

| 字段 | 含义 |
|------|------|
| `jniCode` | 如果是 native 方法，这里是函数指针 |
| `accessFlags` | 方法修饰符（public/static/native/...） |
| `quickCode` | 编译后的入口（AOT/JIT 代码地址） |
| `interpreterCode` | 解释器入口 |

bridge 在初始化时通过扫描/符号推导得到这些字段的偏移（`getArtMethodSpec(vm)`）。

### 10.5.2 replace 的步骤（源码级）

```javascript
replace (impl, isInstanceMethod, argTypes, vm, api) {
    this.originalMethod = fetchArtMethod(this.methodId, vm);   // 备份原 ArtMethod 字段
    const originalFlags = this.originalMethod.accessFlags;

    // 如果已被 Xposed Hook，先跳过 Xposed 的壳
    if ((originalFlags & kAccXposedHookedMethod) !== 0 && xposedIsSupported()) {
        const hookInfo = this.originalMethod.jniCode;
        this.hookedMethodId = hookInfo.add(2 * pointerSize).readPointer();
        this.originalMethod = fetchArtMethod(this.hookedMethodId, vm);
    }

    // 1. 克隆出一个"替身方法"（replacementMethodId）
    const replacementMethodId = cloneArtMethod(this.hookedMethodId, vm);
    patchArtMethod(replacementMethodId, {
        jniCode: impl,                               // 指向 JS 生成的 NativeCallback
        accessFlags: (... | kAccNative | kAccCompileDontBother) >>> 0,
        quickCode: api.artClassLinker.quickGenericJniTrampoline,
        interpreterCode: api.artInterpreterToCompiledCodeBridge
    }, vm);

    // 2. 修改"原方法"的标志，让它走通用 JNI 入口
    patchArtMethod(hookedMethodId, {
        accessFlags: (... | kAccCompileDontBother) >>> 0
    }, vm);

    // 3. 如果原方法已有编译代码（AOT/JIT），直接改它的入口跳转
    if (!isArtQuickEntrypoint(quickCode)) {
        const interceptor = new ArtQuickCodeInterceptor(quickCode);
        interceptor.activate(vm);   // 改 prologue，跳到我们的 thunk
    }

    artController.replacedMethods.set(hookedMethodId, replacementMethodId);
}
```

逐步解释：

1. **克隆 ArtMethod**：把原方法结构复制到新分配的内存，得到"替身"。替身是 native 方法，`jniCode` 指向 Frida 生成的 C 函数（最终调到 JS）。
2. **改原方法标志**：清除 `kAccFastInterpreterToInterpreterInvoke`、`kAccSingleImplementation`、`kAccNterpEntryPointFastPathFlag` 等快速路径标志，并设置 `kAccCompileDontBother`（告诉 ART 别再 JIT 它）。这样解释器/JIT 都会经过通用分发路径。
3. **处理已编译代码**：如果 `quickCode` 指向真实的 AOT 代码（不在 libart 的 trampoline 范围内），就在那段代码的序言处打补丁，跳到 Frida 的 thunk。否则直接调用会绕过 ArtMethod 表，Hook 失效。
4. **登记映射**：`replacedMethods` 记录"原方法 → 替身"，这样在替换函数里调用 `this.original()` 时能恢复原逻辑。

### 10.5.3 为什么要在替身里设置 quickCode

ART 调用 native 方法时，会走 `quickGenericJniTrampoline`（一个通用跳板），它负责：

- 建立 JNI 调用约定（jobject、jclass、参数）；
- 调用 `jniCode`；
- 处理返回值。

所以替身必须是 "native 方法 + quickCode = 通用 JNI 跳板"，这样 ART 自己就会帮你完成 Java → native 的转换。

### 10.5.4 Dalvik 的差异

`DalvikMethodMangler.replace()`：

1. 备份 `Method` 结构体；
2. 设置 `kAccNative`，修正 `registersSize`/`insSize`/`outsSize`；
3. 调用 `dvmUseJNIBridge(methodId, impl)` 让 Dalvik 用 JNI 方式调用。

原理类似，只是结构体布局不同。

### 10.5.5 还原

`revert()`：

```javascript
patchArtMethod(this.hookedMethodId, this.originalMethod, vm);
artController.replacedMethods.delete(this.hookedMethodId);
if (this.interceptor !== null) {
    this.interceptor.deactivate();
    this.interceptor = null;
}
```

注意：**只还原 ArtMethod 字段还不够**，如果打过 prologue 补丁，必须 deactivate，否则原函数入口仍是跳转。

## 10.6 方法调用与重载解析

```javascript
const Foo = Java.use('com.example.Foo');
const f = Foo.$new();                    // 构造
f.bar(1);                                // 按参数类型选重载
f.bar.overload('int').call(f, 1);        // 显式指定
f.bar.overload('java.lang.String').call(f, 'x');
```

- `overload(...)` 返回一个绑定到特定签名的方法对象；
- `.call(thisObj, ...args)` 显式指定接收者（适合从别处拿到方法引用）；
- 静态方法用 `Foo.staticMethod(...)`；
- 构造函数是 `$init`，`$new` 是 `$init` + 分配对象的语法糖。

参数/返回值转换（`lib/types.js`）：

| Java 类型 | JS 表示 |
|-----------|---------|
| `int`/`short`/`byte` | number |
| `long` | `Int64`/number |
| `float`/`double` | number |
| `boolean` | boolean |
| `char` | string（单字符） |
| `String` | JS string（自动转换） |
| 对象 | Java 包装对象（带 `$h`） |
| 数组 | JS 数组/类型化数组 |

## 10.7 Java.choose：在堆里找实例

```javascript
Java.choose('com.example.Foo', {
    onMatch(instance) {
        console.log('found', instance);
        // return 'stop';  // 找到第一个就停
    },
    onComplete() {}
});
```

实现：

1. 暂停所有 ART 线程（或使用 `withRunnableArtThread`）；
2. 遍历堆对象（ART `Heap::VisitObjects` 或 JVMTI `IterateThroughHeap`）；
3. 对每个对象读 `klass`，与目标类比较（支持子类）；
4. 命中则包装成 JS 对象回调 `onMatch`。

代价很高（全堆扫描），不要在热路径频繁调用。

## 10.8 枚举已加载类

```javascript
Java.enumerateLoadedClasses({
    onMatch(name) { console.log(name); },
    onComplete() {}
});
```

ART 下的实现（`lib/android.js` 的 `makeArtClassVisitor`）：

- 找到 `art::ClassLinker::VisitClasses`；
- 构造一个 C 回调（`NativeCallback`）；
- 让 ART 遍历所有已加载的 `mirror::Class`，回调里取类名。

JVMTI 路径则直接调用 `GetLoadedClasses`。

## 10.9 动态加载 DEX

```javascript
const loader = Java.use('dalvik.system.DexClassLoader');
const cl = loader.$new('/data/local/tmp/extra.dex', cacheDir, null, Java.classFactory.loader);
Java.classFactory.loader = cl;
const Extra = Java.use('com.example.Extra');
```

还有更高级的 `Java.openClassFile(path).load()`：bridge 会生成一个 `InMemoryDexClassLoader`（Android 8+）或写临时文件，把 DEX 注入当前进程。

`lib/mkdex.js` 甚至能在运行时**生成 DEX**（用于动态创建类/方法）。

## 10.10 JVMTI 与去优化

- `lib/jvmti.js`：封装 JVMTI 接口（桌面 JVM 与部分 ART 场景）。
- `Java.deoptimizeEverything()` / `deoptimizeBootImage()` / `deoptimizeMethod(method)`：
  - ART 会把方法优化成机器码，某些 Hook 需要"强制解释执行"；
  - 调用 ART 的 `DeoptimizeEverything`，让所有方法回退到解释器；
  - 好处是行为可预测，坏处是性能下降。

## 10.11 常见问题

| 现象 | 原因 | 解决 |
|------|------|------|
| `Java is not defined` | 非 Android 进程 / bridge 未加载 | 确认 `Java.available` |
| `ClassNotFoundException` | 类加载器不对 | 设置 `Java.classFactory.loader`，或在 `Java.perform` 内 use |
| `no methods found` | 方法被混淆/内联/不存在 | `javap`/`dexdump` 确认签名；用 `overload` |
| Hook 后崩溃 | ArtMethod 偏移不匹配（新 Android/厂商 ROM） | 升级 Frida；用 `--runtime=v8` 排除运行时问题；抓 tombstone |
| `this.foo()` 递归 | 在 implementation 里调用同名方法且未走原方法 | 用 `this.foo.call(this, ...)` 或保存 original |
| 枚举类很慢 | `VisitClasses` 全量遍历 | 只在需要时调用 |

---

# 十一、frida-objc-bridge 深度篇：Apple 平台的 Objective-C Hook

## 11.1 初始化：libobjc

`lib/api.js` 的 `getApi()` 从 `libobjc.A.dylib` 解析一批函数：

```javascript
const pending = [{
    module: "libobjc.A.dylib",
    functions: {
        "objc_msgSend": function (address) { this.objc_msgSend = address; },
        "objc_msgSend_stret": function (address) { this.objc_msgSend_stret = address; },
        "objc_msgSend_fpret": function (address) { this.objc_msgSend_fpret = address; },
        "objc_msgSendSuper": ...,
        "class_getName": ['pointer', ['pointer']],
        "class_copyMethodList": ['pointer', ['pointer', 'pointer']],
        "method_getTypeEncoding": ['pointer', ['pointer']],
        "method_setImplementation": ['pointer', ['pointer', 'pointer']],
        "class_addMethod": ['bool', ['pointer', 'pointer', 'pointer', 'pointer']],
        "objc_getClassList": ['int', ['pointer', 'int']],
        "objc_allocateClassPair": ['pointer', ['pointer', 'pointer', 'pointer']],
        // ...
    }
}];
```

加载方式：

1. `Process.findModuleByName('libobjc.A.dylib')`；
2. `enumerateExports()` 建立名字 → 地址表；
3. 每个函数用 `new NativeFunction(addr, retType, argTypes)` 包装；
4. 可选函数（如 `objc_msgSend_stret` 在 ARM64 上不存在）用 `optionals` 标记，缺失时回退。

`ObjC.available` 就是"上面这套是否全部成功"。

## 11.2 objc_msgSend 的多种变体

Objective-C 的方法调用最终是 `objc_msgSend(receiver, selector, ...)`。但返回类型不同，ABI 不同：

| 变体 | 用途 |
|------|------|
| `objc_msgSend` | 普通返回值（整数/指针） |
| `objc_msgSend_fpret` | 返回浮点（x86_64 上浮点寄存器约定不同） |
| `objc_msgSend_stret` | 返回结构体（x86_64 上通过隐藏指针返回） |
| `objc_msgSendSuper` | 调父类实现 |
| `objc_msgSendSuper_stret/fpret` | 父类 + 特殊返回 |

在 ARM64 上，Apple 的 ABI 统一了大部分情况：`stret` 通常不需要，结构体返回用 x8 传递。所以 `api.js` 里如果找不到这些符号就回退到基础版本。

## 11.3 类型编码（Type Encoding）

Objective-C 运行时用字符串描述方法签名，例如：

```
v24@0:8@16
```

拆解：

| 片段 | 含义 |
|------|------|
| `v` | 返回 void |
| `24` | 参数总大小 24 字节 |
| `@` | 参数 1：对象（self） |
| `0` | 偏移 0 |
| `:` | 参数 2：SEL（_cmd） |
| `8` | 偏移 8 |
| `@` | 参数 3：对象 |
| `16` | 偏移 16 |

常见编码：

| 编码 | 类型 |
|------|------|
| `c` | char |
| `i` | int |
| `s` | short |
| `l` | long |
| `q` | long long |
| `C/I/S/L/Q` | 无符号 |
| `f` | float |
| `d` | double |
| `B` | bool |
| `v` | void |
| `*` | char * |
| `@` | id |
| `#` | Class |
| `:` | SEL |
| `^type` | 指针 |
| `{name=...}` | 结构体 |
| `[n type]` | 数组 |

bridge 解析编码后，构造正确的 `NativeFunction` 签名来调用 `objc_msgSend`。这也解释了为什么 Hook 一个方法时能自动知道参数个数和类型。

## 11.4 ObjC.classes：类注册表

```javascript
ObjC.classes.UIViewController;         // 取类
ObjC.classes['UIViewController'];      // 同上
ObjC.classes.NSObject.$methods;        // 方法列表
```

实现（`index.js`）：

1. `objc_getClassList` 拿到所有类；
2. 每个类包装成 `ObjCClass` 对象，惰性解析方法/协议/属性；
3. 用 `Proxy` 拦截属性访问，按类名查找（支持 `$` 前缀的特殊属性）。

类对象上的常用成员：

| 成员 | 含义 |
|------|------|
| `$className` | 类名 |
| `$super` | 父类 |
| `$methods` | 方法名数组 |
| `$ownMethods` | 本类定义的方法 |
| `$protocols` | 协议 |
| `$ivars` | 实例变量 |
| `$alloc()` / `$new()` | 创建实例 |
| `- method` | 实例方法 |
| `+ method` | 类方法 |

## 11.5 Hook 方法：implementation setter

```javascript
const UIApplication = ObjC.classes.UIApplication;
const original = UIApplication['- openURL:options:completionHandler:'].implementation;

UIApplication['- openURL:options:completionHandler:'].implementation =
    new NativeCallback((self, cmd, url, options, handler) => {
        console.log('openURL', new ObjC.Object(url));
        return original(self, cmd, url, options, handler);
    }, 'void', ['pointer', 'pointer', 'pointer', 'pointer', 'pointer']);
```

`implementation` 的 getter/setter（`index.js`）：

- **getter**：`method_getImplementation(method)`。
- **setter**：
  1. 用 `method_getTypeEncoding` 解析签名；
  2. 用 `ObjC.implement(method, fn)` 或 `new NativeCallback` 生成一个符合 ABI 的 IMP；
  3. `method_setImplementation(method, newImp)`；
  4. 保存旧 IMP 供恢复。

`this` 在 JS 回调里是 `ObjCObject` 包装（当签名允许时），可以直接 `this.foo()` 调其他方法。

## 11.6 ObjC.choose：在堆里找对象

```javascript
ObjC.choose(ObjC.classes.UIViewController, {
    onMatch(instance) {
        console.log(instance);
    },
    onComplete() {}
});
```

实现思路：

1. `Process.enumerateRanges('rw-')` 找到堆/数据段；
2. 用 `Memory.scan` 找"看起来像 Objective-C 对象"的指针（对齐、非空、指向可读内存）；
3. 读对象的 `isa`，判断它是否是目标类（或子类）的实例；
4. 命中则包装成 `ObjCObject`。

代价同样很高，且可能误报（任意数据碰巧像对象）。生产环境建议缩小范围（`ObjC.choose` 支持 ranges 参数）。

## 11.7 ObjC.Object：对象包装

```javascript
const obj = new ObjC.Object(handle);
obj.$className;         // 类名
obj.$super;             // 父类对象
obj.$ivars;             // 实例变量
obj.$ownMethods;
obj.$methods;
obj.toString();         // 调 -description
obj.someMethod();       // 动态调用
```

底层：

- 保存 `handle`（id）；
- 每次方法调用都通过 `objc_msgSend`；
- 属性访问映射到 getter/setter 方法。

## 11.8 动态创建类

```javascript
const MyClass = ObjC.registerClass({
    name: 'MyClass',
    superclass: ObjC.classes.NSObject,
    methods: {
        '- init': {
            retType: 'id',
            argTypes: [],
            implementation() { return this; }
        },
        '- foo:': {
            retType: 'void',
            argTypes: ['int'],
            implementation(n) { console.log('foo', n); }
        }
    }
});
```

实现：`objc_allocateClassPair` + `class_addMethod` + `objc_registerClassPair`。

## 11.9 Block 支持

Objective-C block 的内存布局：

```
struct Block {
    void *isa;              // _NSConcreteStackBlock / _NSConcreteGlobalBlock
    int flags;
    int reserved;
    void *invoke;           // 函数指针
    struct BlockDescriptor *descriptor;
    // 捕获的变量...
};
```

`ObjC.Block` 可以：

- 把 block 指针包装成 JS 对象；
- 读取捕获变量；
- 调用 block；
- 创建新 block（用于传给需要 block 参数的 API）。

## 11.10 常见问题

| 现象 | 原因 | 解决 |
|------|------|------|
| `ObjC not defined` | 非 Apple 平台 / 目标进程未加载 libobjc | 检查 `ObjC.available` |
| Hook 不生效 | 方法被内联/直接调用（未走 msgSend） | 需要 hook 调用点或使用 Stalker |
| 崩溃在 `objc_msgSend` | 签名不匹配（尤其结构体/浮点） | 用 `ObjC.implement` 自动推导签名 |
| `choose` 找不到 | 对象在非 rw 区域/已释放 | 检查 ranges；用 `ObjC.chooseSync` 调试 |
| Swift 方法看不到 | Swift 方法可能不走 ObjC 派发 | 用 `frida-swift-bridge` 或直接 hook 符号 |

---

# 十二、frida-swift-bridge 深度篇：Swift 运行时

Swift 比 Objective-C 复杂得多，桥接也更困难。

## 12.1 为什么难

| 难点 | 说明 |
|------|------|
| 名称修饰 | Swift 符号被 mangled（如 `$s4Test3FooC3barSiyF`） |
| 派发方式 | 直接调用、vtable、witness table、ObjC 消息派发混用 |
| 类型系统 | 值类型/引用类型/泛型/协议，ABI 不同 |
| 元数据 | 类型信息存在 Mach-O 的特殊 section（`__swift5_types` 等） |
| 反射 | 需要解析 metadata、descriptor、field descriptor |

## 12.2 结构

```
frida-swift-bridge/
├── index.ts
├── lib/
│   ├── abi/           # Swift ABI（寄存器/栈约定、值见证表）
│   ├── basic/         # 基础类型（String/Array/Optional 等）
│   ├── reflection/    # 元数据与字段反射
│   └── runtime/       # Swift runtime 函数封装（demangle 等）
├── abi/
├── basic/
├── reflection/
├── runtime/
└── test/
```

## 12.3 核心能力（设计目标）

1. **符号解析**：`Swift.demangle(name)` 把 mangled 名还原成可读签名。
2. **类型枚举**：从 Mach-O 的 `__swift5_types`/`__swift5_type_metadata` 找到所有类型。
3. **方法调用**：按 Swift ABI 构造参数（尤其 self、泛型、thick function）。
4. **内存布局**：读取结构体字段（依赖 field descriptor）。
5. **与 ObjC 互操作**：`@objc` 暴露的方法仍可用 ObjC bridge Hook。

## 12.4 实践中怎么用

Swift 桥接目前仍在演进。逆向时的常见策略：

1. **优先找 `@objc` 方法**：它们走 ObjC 派发，`ObjC.classes` 可以直接 Hook。
2. **找 Swift 符号**：`Module.enumerateSymbols()` 里搜索 demangled 名，然后 `Interceptor.attach`。
3. **需要类型信息时**：用 `Swift` API 读取 metadata（如果版本支持）。
4. **复杂场景**：结合静态分析（Ghidra/IDA）确定函数地址与签名，再手工构造 `NativeFunction`。

---

# 十三、frida-compile 深度篇：脚本打包

## 13.1 它解决什么

原生 Frida 脚本是单个 JS 文件，没有模块系统。但真实项目需要：

- TypeScript 类型检查；
- 多文件拆分；
- 引入 npm 包（如工具库、加密库）；
- 现代语法（ESM、async）。

`frida-compile` 把这些打包成 GumJS 能执行的单文件。

## 13.2 用法

```bash
# 单次编译
frida-compile agent.ts -o agent.js -c

# 监听模式（改文件自动重编译）
frida-compile agent.ts -o agent.js -w
```

- `-c`：压缩（minify）。
- `-w`：watch。
- 输入可以是 `.js`/`.ts`/`.tsx`。

## 13.3 内部

- 使用 **esbuild** 做打包与转译；
- 自定义 resolver 处理 `frida` 相关的类型（`@types/frida-gum`）；
- 输出 IIFE/单文件，去掉 `import/export`；
- 可选 sourcemap（但 GumJS 不一定支持，调试时注意）。

## 13.4 工程结构建议

```
my-agent/
├── package.json
├── tsconfig.json
├── src/
│   ├── index.ts        # 入口：安装 Hook
│   ├── hooks/
│   │   ├── crypto.ts
│   │   └── network.ts
│   ├── utils/
│   │   └── memory.ts
│   └── types/
│       └── frida-gum.d.ts
└── agent.js            # 编译产物
```

```typescript
// src/index.ts
import { hookCrypto } from './hooks/crypto';
import { hookNetwork } from './hooks/network';

Java.perform(() => {
    hookCrypto();
    hookNetwork();
});
```

```bash
frida-compile src/index.ts -o agent.js
frida -U -f com.example.app -l agent.js --no-pause
```

---

# 十四、releng 深度篇：构建、依赖与发布

## 14.1 为什么需要 releng

Frida 要支持：

- 5+ 操作系统 × 5+ CPU 架构；
- Android NDK / Xcode / MSVC 多套工具链；
- 静态链接（devkit）与动态库；
- Python wheel / npm 包 / NuGet / SwiftPM 多种分发格式。

没有一套自动化构建工程是不可能的。

## 14.2 关键脚本

| 文件 | 作用 |
|------|------|
| `deps.py` / `deps.toml` | 依赖清单：版本、URL、补丁、构建方式 |
| `env.py` | 构建环境抽象（编译器、sysroot、flags） |
| `env_android.py` | Android NDK 环境 |
| `env_apple.py` | Xcode/iOS/macOS 环境 |
| `env_generic.py` | 通用 Unix 环境 |
| `winenv.py` | Windows/MSVC 环境 |
| `machine_spec.py` | 目标架构描述（arch、os、abi） |
| `machine_file.py` | 生成 Meson cross file |
| `meson_configure.py` | 配置 Meson（选择组件、依赖路径） |
| `meson_make.py` | 调用 ninja 构建 |
| `mkdevkit.py` | 生成 devkit（头文件+静态库+示例） |
| `sync-from-upstream.py` | 同步 fork 的上游仓库 |

## 14.3 依赖管理

`deps.toml` 里每一项大致包含：

```toml
[glib]
version = "2.xx.x"
url = "https://..."
build = "meson"
patches = ["..."]
```

Frida 对很多依赖做了 fork（在 `frida` 组织下），原因：

- 需要支持冷门架构（如 QNX、MIPS）；
- 需要裁剪体积；
- 需要修复上游未合并的 bug。

`deps.py` 会：

1. 下载源码到 `deps/`；
2. 打补丁；
3. 用统一工具链编译；
4. 产出静态库供 frida-gum/core 链接。

## 14.4 构建流程

```bash
cd /Users/XPENG/Workspaces/Frida/frida
make                # 或 ./configure && make
```

内部：

```
Makefile
  → releng/meson_configure.py
      → 读取 machine_spec（本机或交叉目标）
      → 生成 build/ 目录与 cross file
  → releng/meson_make.py
      → ninja -C build
  → 打包脚本（Python wheel、npm、devkit）
```

## 14.5 devkit

```bash
python releng/mkdevkit.py -t frida-core -o /tmp/devkit
```

产出：

```
/tmp/devkit/
├── include/        # gum/core 头文件
├── lib/            # 静态库
└── examples/       # 示例
```

用途：把你的 C/C++ 工具（如自定义注入器、插件）静态链接 Frida 引擎。

## 14.6 交叉编译（Android 示例）

```bash
python releng/meson_configure.py \
    --host=android-arm64 \
    --buildtype=release
ninja -C build-android-arm64
```

`env_android.py` 会设置：

- NDK 路径；
- `CC`/`CXX`/`AR`；
- `--sysroot`；
- API level；
- 链接选项（`-llog` 等）。

---

# 十五、核心机制专题

## 15.1 注入机制：把 agent 送进进程

### 15.1.1 Linux / Android

经典 ptrace 注入：

```
1. ptrace(PTRACE_ATTACH, pid)       // 附加，目标暂停
2. waitpid(pid)                     // 等停止
3. PTRACE_GETREGS                   // 保存寄存器
4. 在目标内存找/分配空间：
     - 通过 remote syscall 调 mmap
     - 或复用目标已有的可写可执行页
5. 写入 shellcode：
     - 保存参数
     - 调用 dlopen("frida-agent.so", RTLD_NOW)
     - 返回
6. PTRACE_SETREGS                   // PC 指向 shellcode
7. PTRACE_CONT                      // 执行
8. 等待 dlopen 完成（用断点/轮询）
9. 恢复寄存器，PTRACE_DETACH
```

难点：

- **SELinux**：Android 上 ptrace 其他进程受严格限制，通常需要 root 或同 UID；
- **W^X**：Android 10+ 禁止可写可执行内存，需要"先写后改执行"；
- **ART 线程状态**：注入时若目标线程处于 GC 暂停点，操作要小心；
- **zygote**：spawn 时通常在 zygote fork 后的早期注入。

Frida 的实现：`gum/backend-linux/gumprocess-linux.c` + `lib/payload/`。

### 15.1.2 macOS / iOS

```
1. task_for_pid(pid, &task)          // 需要权限/entitlement
2. mach_vm_allocate(task, &addr, size, ...)
3. mach_vm_write(task, addr, payload, ...)
4. thread_create_running(task, ...)  // 创建远程线程执行 loader
5. loader 调 dlopen("frida-agent.dylib")
6. 等待完成，恢复
```

iOS 特殊点：

- **代码签名**：arm64e 上指针带 PAC；注入的代码必须签名或使用 JIT；
- **entitlements**：`task_for_pid` 需要 `com.apple.security.get-task-allow` 或越狱；
- **dyld 共享缓存**：系统库不在磁盘上，模块枚举依赖 dyld API；
- **gadget**：免越狱路线通过重签名把 gadget 嵌进 App。

### 15.1.3 Windows

```
1. OpenProcess(PROCESS_ALL_ACCESS, pid)
2. VirtualAllocEx(..., MEM_COMMIT, PAGE_EXECUTE_READWRITE)
3. WriteProcessMemory(..., dllPath)
4. CreateRemoteThread(..., LoadLibraryW, dllPath)
5. WaitForSingleObject
```

难点：

- **CFG（Control Flow Guard）**：间接调用目标必须合法；
- **ACG（Arbitrary Code Guard）**：禁止动态生成可执行代码；
- **杀软**：远程线程注入是重点监控行为；
- **位数**：32 位注入器不能注入 64 位进程（反之亦然）。

Frida 也支持"manual mapping"式注入（不调用 LoadLibrary），以减少痕迹。

## 15.2 通信机制：pipe

Host 与 agent 之间需要一条**双向字节流**。实现（`lib/pipe/`）：

| 平台 | 机制 |
|------|------|
| Unix | `socketpair(AF_UNIX, SOCK_STREAM)` |
| Windows | 命名管道（`CreateNamedPipe`），带 SDDL 控制权限 |
| 跨设备 | frida-server 转发（TCP/USB） |

消息分帧：

```
[4 字节长度][JSON 元数据][可选二进制数据]
```

- JSON 部分包含 `type`、`payload`；
- 二进制部分用于 `ArrayBuffer`，避免 Base64 膨胀；
- 大消息分块传输，接收方拼装。

## 15.3 线程与 TLS

Frida 需要回答："当前是哪个线程？它是否已经在 Hook 调用中？它的 JS 上下文是什么？"

- `gumthreadregistry.c`：全局线程注册表，记录线程 ID、TLS 块；
- `gumtls.c`：跨平台 TLS 抽象（`__thread`、`TlsAlloc`、pthread keys）；
- 每个线程有：
  - Interceptor guard（防重入）
  - 调用栈（`GumInvocationStack`）
  - Stalker 执行上下文（如果被 follow）
  - JS 调度状态

## 15.4 异常处理

Hook 时可能遇到：

- 目标指令无法重定位；
- 访问了不可读内存；
- 修改了正在执行的代码页；
- Stalker 翻译到非法指令。

`gumexceptor.c` 安装平台异常处理器（signal/VEH/Mach exception），把异常转换成：

- 可恢复的错误（返回失败码）；
- 或转发给 `Process.setExceptionHandler` 的 JS 回调。

## 15.5 反调试与反 Hook（理解检测原理）

> 以下内容仅用于**授权测试与防护研究**。请只对你拥有或获授权的应用进行操作。

常见检测思路与对应原理（帮助你排查"为什么 Hook 没生效"）：

| 检测点 | 原理 | Frida 相关特征 |
|--------|------|---------------|
| 端口扫描 | 连接 `127.0.0.1:27042` | frida-server 默认端口 |
| 进程名/文件扫描 | 找 `frida-server`、`frida-agent`、`gadget` 字符串 | agent 路径/模块名 |
| `/proc/self/maps` | 找匿名可执行段、异常模块 | Stalker 翻译缓存、trampoline |
| 代码校验 | 对函数序言做哈希 | Interceptor 改写了入口字节 |
| 线程枚举 | 找陌生线程 | agent 的通信/JS 线程 |
| 调试器检测 | `ptrace(PTRACE_TRACEME)`、`sysctl` | 注入时曾 attach |
| 时序检测 | 测函数执行时间 | Stalker/日志导致变慢 |
| 完整性检测 | 校验 so 的 CRC/签名 | 重打包 gadget 会改变签名 |

对应的**合法调试思路**：

- 用 `frida-gadget`（不需要 ptrace）替代 server；
- 用 `Stalker.exclude()` 避免翻译敏感模块；
- 避免在高频函数里 `console.log`；
- 用 `CModule` 把 Hook 逻辑下沉到 C，减少可观测开销；
- 先静态分析定位检测函数，再决定是否绕过（在授权范围内）。

## 15.6 PAC / BTI / W^X 等现代缓解

| 机制 | 影响 | Frida 的应对 |
|------|------|-------------|
| PAC（ARM64e） | 函数指针带签名，篡改会崩溃 | `gum_sign_code_pointer`/`gum_strip_code_pointer` |
| BTI | 间接跳转目标必须是合法入口 | Writer 生成带 `bti` 的桩 |
| W^X | 不允许同时可写可执行 | `gum_query_rwx_support()`，必要时分阶段改保护 |
| CFG/ACG（Windows） | 限制间接调用/动态代码 | 使用合法入口、`SetProcessValidCallTargets`（若有权限） |
| SELinux（Android） | 限制 ptrace/execmem | root/server 或 gadget |

---

# 十六、逆向实战：Android / iOS / macOS 完整示例

> 所有示例仅用于学习与你拥有/获授权的目标。

## 16.1 Android：Hook Java 方法（含重载与构造）

```javascript
Java.perform(function () {
    const MainActivity = Java.use('com.example.app.MainActivity');

    // Hook 指定重载
    MainActivity.onCreate.overload('android.os.Bundle').implementation = function (bundle) {
        console.log('[+] onCreate, bundle =', bundle);
        this.onCreate(bundle);
    };

    // Hook 构造函数
    MainActivity.$init.overload().implementation = function () {
        console.log('[+] MainActivity constructed');
        this.$init();
    };

    // Hook 静态方法
    const Utils = Java.use('com.example.app.Utils');
    Utils.checkLicense.overload('java.lang.String').implementation = function (key) {
        console.log('[+] checkLicense(', key, ')');
        const result = this.checkLicense(key);
        console.log('[+] result =', result);
        return true;   // 强制通过
    };
});
```

要点：

- `overload` 必须写完整类型（包括包名）。
- 在 implementation 里调用 `this.method(...)` 会走原方法（bridge 已处理）。
- 修改返回值直接 `return` 新值。

## 16.2 Android：Hook Native 函数并解析参数

```javascript
const base = Module.findBaseAddress('libtarget.so');
const func = base.add(0x1234);          // 无符号时按偏移

Interceptor.attach(func, {
    onEnter(args) {
        const a = args[0].toInt32();           // int
        const b = args[1].toInt32();
        const cstr = args[2].readCString();    // char*
        const buf = args[3].readByteArray(16); // uint8_t[16]
        console.log(`func(${a}, ${b}, "${cstr}")`);
        console.log(hexdump(buf, { length: 16 }));
        this.a = a;
    },
    onLeave(retval) {
        console.log('ret =', retval.toInt32());
    }
});
```

如果是 C++ 方法（thiscall）：

- ARM64：`this` 在 `x0`，参数从 `x1` 开始；
- x86_64：`this` 在 `rdi`，参数从 `rsi` 开始；
- 可以直接用 `this.context.x0` 读寄存器。

## 16.3 Android：Hook JNI 函数

```javascript
const addr = Module.findExportByName('libtarget.so', 'Java_com_example_Native_sign');
Interceptor.attach(addr, {
    onEnter(args) {
        // JNIEnv*, jobject, jstring...
        const env = args[0];
        const jstr = args[2];
        const str = Java.vm.getEnv().getStringUtfChars(jstr, null).readCString();
        console.log('sign input =', str);
    }
});
```

也可以用 `Java.use` 直接 Hook Java 层声明为 `native` 的方法（bridge 会走 ArtMethod 路径）。

## 16.4 Android：绕过 SSL Pinning（学习示例）

```javascript
Java.perform(function () {
    const X509TrustManager = Java.use('javax.net.ssl.X509TrustManager');
    const SSLContext = Java.use('javax.net.ssl.SSLContext');

    const TrustManager = Java.registerClass({
        name: 'com.example.TrustAll',
        implements: [X509TrustManager],
        methods: {
            checkClientTrusted(chain, authType) {},
            checkServerTrusted(chain, authType) {},
            getAcceptedIssuers() { return []; }
        }
    });

    const TrustManagers = [TrustManager.$new()];
    const init = SSLContext.init.overload(
        '[Ljavax.net.ssl.KeyManager;',
        '[Ljavax.net.ssl.TrustManager;',
        'java.security.SecureRandom');
    init.implementation = function (km, tm, sr) {
        init.call(this, km, TrustManagers, sr);
    };
});
```

原理：替换 `SSLContext.init` 的 TrustManager，让证书校验永远通过。仅用于授权测试。

## 16.5 iOS：Hook Objective-C 方法

```javascript
if (!ObjC.available)
    throw new Error('ObjC not available');

const cls = ObjC.classes.NSURLSession;
const method = cls['- dataTaskWithRequest:completionHandler:'];
const original = method.implementation;

method.implementation = ObjC.implement(method, function (handle, selector, request, handler) {
    const req = new ObjC.Object(request);
    console.log('[+] request =', req.URL().absoluteString().toString());
    return original(handle, selector, request, handler);
});
```

说明：

- `ObjC.implement(method, fn)` 会根据方法签名生成合法 IMP；
- 第一个参数是 `self`（handle），第二个是 `_cmd`；
- 返回值和原方法一致。

## 16.6 iOS：追踪方法调用

```javascript
const target = ObjC.classes.SomeClass['- someMethod:'];
Interceptor.attach(target.implementation, {
    onEnter(args) {
        const self = new ObjC.Object(args[0]);
        const cmd = args[1];
        console.log('[+]', self.$className, ObjC.selectorAsString(cmd));
        this.self = self;
    },
    onLeave(retval) {
        console.log('[+] returned', retval);
    }
});
```

## 16.7 iOS：Stalker 追踪函数内部

```javascript
const target = Module.findExportByName(null, 'CC_MD5');

Interceptor.attach(target, {
    onEnter() {
        Stalker.follow(this.threadId, {
            events: { call: true },
            onCallSummary(summary) {
                Object.entries(summary).forEach(([addr, count]) => {
                    const p = ptr(addr);
                    const sym = DebugSymbol.fromAddress(p);
                    console.log(sym.name || p, count);
                });
            }
        });
    },
    onLeave() {
        Stalker.unfollow(this.threadId);
        Stalker.flush();
    }
});
```

## 16.8 macOS：本地进程 Hook 与 RPC

**agent.js**

```javascript
rpc.exports = {
    listModules() {
        return Process.enumerateModules().map(m => ({
            name: m.name, base: m.base.toString(), size: m.size
        }));
    },
    hookOpen() {
        const open = Module.findExportByName(null, 'open');
        Interceptor.attach(open, {
            onEnter(args) {
                this.path = args[0].readUtf8String();
            },
            onLeave(retval) {
                send({ type: 'open', path: this.path, fd: retval.toInt32() });
            }
        });
        return true;
    }
};
```

**host.py**

```python
import frida, sys

session = frida.attach('Safari')
script = session.create_script(open('agent.js').read())
script.on('message', lambda m, d: print(m))
script.load()

print(script.exports_sync.list_modules()[:3])
script.exports_sync.hook_open()

sys.stdin.read()
```

## 16.9 通用：Hook dlopen，捕获动态加载的库

```javascript
const dlopen = Module.findExportByName(null, 'dlopen');
const android_dlopen_ext = Module.findExportByName(null, 'android_dlopen_ext');

function onDlopen(path) {
    console.log('[dlopen]', path);
    // 库加载完成后，等一会儿再枚举模块
    setTimeout(() => {
        const m = Process.findModuleByName(path.split('/').pop());
        if (m) console.log('  base =', m.base, 'size =', m.size);
    }, 100);
}

Interceptor.attach(dlopen, {
    onEnter(args) { this.path = args[0].readCString(); },
    onLeave(retval) { if (this.path) onDlopen(this.path); }
});

if (android_dlopen_ext !== null) {
    Interceptor.attach(android_dlopen_ext, {
        onEnter(args) { this.path = args[0].readCString(); },
        onLeave(retval) { if (this.path) onDlopen(this.path); }
    });
}
```

## 16.10 通用：内存搜索与修改

```javascript
// 在 libtarget.so 的可读段里搜索特征
const mod = Process.getModuleByName('libtarget.so');
mod.enumerateRanges('r--').forEach(range => {
    Memory.scan(range.base, range.size, 'DE AD BE EF', {
        onMatch(address) {
            console.log('found at', address);
            // 验证上下文
            console.log(hexdump(address.sub(16), { length: 48 }));
        },
        onComplete() {}
    });
});
```

## 16.11 通用：用 CModule 加速高频 Hook

```javascript
const cm = new CModule(`
#include <gum/guminterceptor.h>
#include <stdio.h>

static int call_count = 0;

void
on_enter (GumInvocationContext * ic)
{
    call_count++;
}
`);

const onEnter = new NativeCallback(cm.on_enter, 'void', ['pointer']);
Interceptor.attach(target, { onEnter });
```

## 16.12 通用：枚举导出并批量 Hook

```javascript
const mod = Process.getModuleByName('libcrypto.so');
const targets = mod.enumerateExports()
    .filter(e => e.name.startsWith('EVP_'))
    .map(e => e.address);

targets.forEach(addr => {
    try {
        Interceptor.attach(addr, {
            onEnter() { console.log('called', DebugSymbol.fromAddress(this.returnAddress)); }
        });
    } catch (e) {
        console.log('attach failed', addr, e.message);
    }
});
```

---

# 十七、排错手册：Hook 失败怎么办

## 17.1 连接类错误

| 错误 | 含义 | 排查 |
|------|------|------|
| `Failed to connect to remote frida-server` | 连不上 server | `adb devices`；`adb forward`；server 是否启动；端口是否被占 |
| `unable to connect to remote frida-server: closed` | server 崩了/版本不匹配 | 用与 Host 相同版本的 server |
| `Failed to spawn: unable to find app` | 包名错/未安装 | `frida-ps -Uai` 确认 |
| `permission denied` | 权限不足 | root/越狱；或改用 gadget |
| `device not found` | USB 未识别 | 数据线/驱动/usbmuxd |

## 17.2 脚本类错误

| 错误 | 含义 | 解决 |
|------|------|------|
| `Java is not defined` | 非 Android 或 bridge 未初始化 | 检查 `Java.available`；确认目标进程 |
| `ObjC is not defined` | 非 Apple 平台 | 检查 `ObjC.available` |
| `Error: expected a pointer` | 传了 number 而非 NativePointer | `ptr(x)` 包装 |
| `TypeError: cannot read property 'readUtf8String' of null` | 地址为空 | 检查 `Module.findExportByName` 返回值 |
| `Error: unable to find module 'xxx'` | 模块未加载/名字不对 | `Process.enumerateModules()` 确认真实名字 |
| `Error: access violation` | 读了非法内存 | 用 `Memory.readByteArray` 或先 `Process.findRangeByAddress` |
| `Error: invalid instruction` | 目标不是函数入口 | 用反汇编确认；ARM Thumb 需 `addr.or(1)` |

## 17.3 Hook 不生效

按顺序排查：

1. **地址对吗？**
   ```javascript
   console.log(Module.findExportByName(null, 'open'));
   console.log(Process.findModuleByAddress(addr));
   ```
2. **函数真的被调用了吗？** 先 Hook 一个确定会调用的函数（如 `malloc`）。
3. **是否被内联/直接调用？** C++ 内联函数、Swift 直接派发、LTO 优化都可能绕过 Hook 点。
4. **是否在错误的进程？** Android 多进程 App（`:remote`）需要分别 attach。
5. **是否被反 Hook 检测？** 见 15.5。
6. **是否是 PLT/GOT 调用？** 某些调用走 GOT，Hook 导出符号可能不影响已解析的 GOT 表项；可以 Hook `dlopen`/`dlsym` 或直接改 GOT。

## 17.4 Java Hook 特有

| 现象 | 排查 |
|------|------|
| `ClassNotFoundException` | 类加载器不对；在 `Java.perform` 里 use；或 `Java.classFactory.loader = ...` |
| `no such method` | 签名写错；用 `javap -s` 查真实签名 |
| 重载歧义 | 显式 `.overload(...)` |
| Hook 后 App 闪退 | ArtMethod 偏移不匹配；换 Frida 版本；抓 logcat/tombstone |
| 枚举类为空 | ART 版本不兼容；尝试 `Java.enumerateLoadedClassesSync()` |

## 17.5 性能问题

| 症状 | 原因 | 优化 |
|------|------|------|
| App 卡顿 | 高频 Hook + `console.log` | 去掉日志；用计数器；CModule |
| Stalker 极慢 | `exec` 事件全开 | 只开 `call`；`exclude` 系统库 |
| 内存暴涨 | 事件队列积压 | `onCallSummary`；降低事件量；`Stalker.flush()` |
| 启动变慢 | spawn 后加载大脚本 | 拆分脚本；懒加载 bridge |

## 17.6 崩溃分析

1. **Android**：`adb logcat`、`/data/tombstones/`、`frida-server -v`。
2. **iOS**：Xcode Devices 的 crash log、`Console.app`。
3. **macOS**：`~/Library/Logs/DiagnosticReports/`。
4. **通用**：在脚本里 `Process.setExceptionHandler` 打印上下文。

---

# 十八、学习路线、调试技巧与术语表

## 18.1 推荐学习路线

```
阶段 1：会用（1~2 周）
  ├─ 安装 frida-tools，跑通 frida-ps / frida-trace
  ├─ 写 Interceptor.attach Hook open/malloc
  ├─ 学会 Process/Module/Memory 常用 API
  └─ 学会 Java.perform/Java.use（Android）或 ObjC.classes（iOS）

阶段 2：懂原理（2~4 周）
  ├─ 读本文第 3~6 章
  ├─ 读 guminterceptor.c 的 attach/begin_invocation
  ├─ 读 gumstalker.c 的 follow/translate（不必逐行）
  ├─ 读 frida-core/src/frida.vala 的 Device/Session/Script
  └─ 用 CModule 写一个小 Hook

阶段 3：平台深入（1~2 月）
  ├─ Android：读 frida-java-bridge 的 class-factory/android
  │    └─ 理解 ArtMethod 布局与替换
  ├─ iOS：读 frida-objc-bridge 的 index/api
  │    └─ 理解 msgSend 与类型编码
  └─ 学会用 Stalker 做指令级分析

阶段 4：定制与贡献
  ├─ 交叉编译 frida-server/gadget
  ├─ 给 bridge 提交兼容性修复
  └─ 写自己的绑定（参考 frida-python/frida_bindgen）
```

## 18.2 调试 Frida 源码的技巧

1. **从测试用例入手**：`frida-gum/tests/` 里有每个 API 的最小示例。
2. **打开 gum 日志**：`GUM_DEBUG=1` 或编译 debug 版。
3. **用 `frida-trace` 验证地址**：确认函数地址、参数。
4. **读符号**：`nm -D`、`readelf -s`、`otool -Iv`。
5. **对照 Host/Target 两端日志**：Host 的异常往往对应 Target 的崩溃。
6. **最小复现**：把脚本缩到 10 行以内，排除干扰。

## 18.3 常用源码入口速查

| 想了解 | 看这里 |
|--------|--------|
| 设备/会话/脚本 API | `frida-core/src/frida.vala` |
| 后端聚合 | `frida-core/src/host-session-service.vala` |
| server 启动 | `frida-core/server/server.vala` |
| agent 初始化 | `frida-core/lib/agent/agent.vala` |
| gadget | `frida-core/lib/gadget/gadget.vala` |
| Host↔Agent RPC | `frida-core/lib/base/rpc.vala`、`gumjs/runtime/message-dispatcher.js` |
| 函数 Hook | `frida-gum/gum/guminterceptor.c` |
| 指令追踪 | `frida-gum/gum/gumstalker.c` |
| 内存 | `frida-gum/gum/gummemory.c` |
| 模块解析 | `frida-gum/gum/gumelfmodule.c`、`gumdarwinmodule.c` |
| JS 绑定 | `frida-gum/bindings/gumjs/gumquick*.c` |
| JS 标准库 | `frida-gum/bindings/gumjs/runtime/*.js` |
| Java Hook | `frida-java-bridge/lib/android.js`、`class-factory.js` |
| ObjC Hook | `frida-objc-bridge/index.js`、`lib/api.js` |
| 命令行 | `frida-tools/frida_tools/tracer.py`、`repl.py` |
| Python 绑定生成 | `frida-python/frida/frida_bindgen/` |
| 构建 | `releng/deps.py`、`meson_configure.py` |

## 18.4 术语表

| 术语 | 解释 |
|------|------|
| **Agent** | 注入目标进程的 Frida 运行时库 |
| **Gadget** | 可嵌入 App 的 agent 变体 |
| **Server** | 设备上的守护进程，负责注入 agent 与转发消息 |
| **Session** | 一次附加连接 |
| **Script** | 在 agent 中运行的一段 JS |
| **RPC** | Host 与脚本之间的远程调用 |
| **Payload** | 注入时执行的引导代码 |
| **Interceptor** | 函数级 Hook 引擎 |
| **Trampoline** | 保存/恢复上下文、执行被搬走指令的跳板 |
| **Relocator** | 搬运指令时修正地址的组件 |
| **Stalker** | 动态二进制翻译追踪引擎 |
| **ExecBlock** | Stalker 的翻译单元（通常是一个基本块） |
| **Backpatch** | 把已生成代码中的跳转目标补丁到新块 |
| **Event sink** | Stalker 事件的消费者 |
| **GumJS** | gum 的 JavaScript 绑定层 |
| **Bridge** | Java/ObjC/Swift 运行时桥接库 |
| **ArtMethod** | ART 中表示 Java 方法的结构体 |
| **IMP** | Objective-C 方法实现函数指针 |
| **Type encoding** | Objective-C 的方法签名编码字符串 |
| **PAC** | ARM 指针认证（Pointer Authentication） |
| **BTI** | ARM 分支目标识别（Branch Target Identification） |
| **W^X** | 内存不可同时可写可执行 |
| **CFG/ACG** | Windows 控制流保护/任意代码保护 |
| **spawn gating** | 拦截并暂停新创建的进程 |

---

## 结语

把 Frida 拆开看，它其实只做了三件事：

1. **进得去**：注入（ptrace/task_for_pid/CreateRemoteThread/gadget）。
2. **管得住**：Interceptor 改函数、Stalker 改执行流、Memory 改数据。
3. **说得上话**：pipe + JSON 消息 + RPC，把 Host 的意图翻译成 Target 内的动作。

剩下的都是工程细节：跨平台抽象（backend）、机器码生成（Writer/Relocator）、JS 绑定（GumJS）、运行时桥接（Java/ObjC/Swift）、打包分发（releng）。

当你能把一条 `frida -U -f app -l hook.js` 命令拆成第 3 章的 12 步，并且知道每一步对应哪个源文件时，你就真正"读懂" Frida 了。

---

## 附录 A：仓库路径速查

```
/Users/XPENG/Workspaces/Frida/
├── frida/                     # 主仓库（聚合构建）
│   ├── releng/                # 构建脚本
│   └── subprojects/
├── frida-core/
│   ├── src/frida.vala         # 高层 API
│   ├── src/host-session-service.vala
│   ├── src/control-service.vala
│   ├── src/droidy/            # Android ADB
│   ├── src/fruity/            # iOS USB
│   ├── src/simmy/             # iOS 模拟器
│   ├── src/{darwin,linux,windows,freebsd,qnx}/
│   ├── lib/agent/             # frida-agent
│   ├── lib/gadget/            # frida-gadget
│   ├── lib/payload/           # 注入 payload
│   ├── lib/base/              # RPC、session 胶水
│   ├── lib/pipe/              # 通信管道
│   ├── server/                # frida-server
│   ├── inject/                # frida-inject
│   └── tests/
├── frida-gum/
│   ├── gum/guminterceptor.c
│   ├── gum/gumstalker.c
│   ├── gum/gummemory.c
│   ├── gum/gumelfmodule.c
│   ├── gum/gumdarwinmodule.c
│   ├── gum/arch-*/            # Writer/Relocator
│   ├── gum/backend-*/         # 平台后端
│   ├── bindings/gumjs/        # JS 绑定
│   │   ├── gumquick*.c        # QuickJS 实现
│   │   ├── gumv8*.c           # V8 实现
│   │   └── runtime/*.js       # JS 标准库
│   ├── libs/gum/              # heap/prof 扩展
│   └── tests/
├── frida-tools/frida_tools/
├── frida-python/frida/frida_bindgen/
├── frida-node/src/
├── frida-java-bridge/
│   ├── index.js
│   └── lib/{api,android,class-factory,env,types,jvmti,mkdex}.js
├── frida-objc-bridge/
│   ├── index.js
│   └── lib/{api,fastpaths}.js
├── frida-swift-bridge/
│   └── lib/{abi,basic,reflection,runtime}/
├── frida-compile/
├── frida-clr/
├── frida-qml/
├── frida-swift/
├── frida-website/
└── releng/
```

## 附录 B：常用命令速查

```bash
# 设备与进程
frida-ls-devices
frida-ps -U
frida-ps -Uai

# 附加与脚本
frida -U -n com.example.app -l hook.js
frida -U -f com.example.app -l hook.js --no-pause
frida -p 1234 -l hook.js

# 追踪
frida-trace -U -f com.example.app -i "open*"
frida-trace -U -f com.example.app -j "*!*check*"
frida-trace -U -f com.example.app -O "-[NSURL *]"

# 编译脚本
frida-compile agent.ts -o agent.js -w

# Android server
adb push frida-server /data/local/tmp/
adb shell "chmod 755 /data/local/tmp/frida-server"
adb shell "/data/local/tmp/frida-server &"
adb forward tcp:27042 tcp:27042
```

## 附录 C：参考文档

- 官方文档：`https://frida.re/docs/`
- JavaScript API：`https://frida.re/docs/javascript-api/`
- 本仓库文档站源码：`frida-website/`
- 各模块 README：见对应仓库根目录

---

*本文基于本地 clone 的源码整理。Frida 迭代很快，具体行号/字段偏移请以你所用版本的源码为准；但架构与原理是稳定的。*
