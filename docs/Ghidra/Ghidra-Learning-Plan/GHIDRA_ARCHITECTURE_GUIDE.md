# Ghidra 源码架构与原理深度学习手册

> 本文基于 Ghidra 开源仓库（`NationalSecurityAgency/ghidra`），从源码实现角度详细讲解每个核心模块的原理、关键类、协作方式，并辅以代码示例。适合希望深入理解 Ghidra 内部机制的学习者。

---

## 目录

1. [Ghidra 全景图](#一-ghidra-全景图)
2. [构建系统与项目结构](#二-构建系统与项目结构)
3. [Framework 基础框架层](#三-framework-基础框架层)
4. [程序模型：Program 的五脏六腑](#四-程序模型program-的五脏六腑)
5. [地址空间模型](#五-地址空间模型)
6. [P-code：统一的中间表示](#六-p-code统一的中间表示)
7. [Sleigh 处理器描述语言](#七-sleigh-处理器描述语言)
8. [反编译器架构](#八-反编译器架构)
9. [Analyzer 自动分析框架](#九-analyzer-自动分析框架)
10. [脚本系统](#十-脚本系统)
11. [PyGhidra Python 绑定](#十一-pyghidra-python-绑定)
12. [调试器架构](#十二-调试器架构)
13. [文件加载器 Loader](#十三-文件加载器-loader)
14. [完整实战脚本示例](#十四-完整实战脚本示例)
15. [学习路线与调试技巧](#十五-学习路线与调试技巧)

---

## 一、Ghidra 全景图

### 1.1 Ghidra 是什么

Ghidra 是一个**软件逆向工程框架（SRE Framework）**，由 NSA 开源。它不是一个单一工具，而是一个可扩展的平台，核心能力包括：

- **反汇编**：把机器码解析成汇编指令
- **反编译**：把机器码/汇编还原成类 C 代码
- **数据类型分析**：结构体、枚举、指针、数组等
- **控制流与函数图**：CFG、调用图、交叉引用
- **自动分析**：通过 Analyzer 插件自动识别函数、字符串、引用等
- **脚本与扩展**：Java、Python 脚本和插件扩展
- **调试**：连接 GDB/LLDB 等后端进行动态调试

### 1.2 技术栈

| 层级 | 技术 | 作用 |
|------|------|------|
| 语言 | Java（主）、C++（反编译引擎）、Sleigh（处理器描述）、Python（PyGhidra） | 多语言协作 |
| 构建 | Gradle | 模块构建、依赖管理、发布打包 |
| GUI | Swing + 自研 Docking 框架 | 可拖拽停靠界面 |
| 数据存储 | 自研 DB（基于 B+ 树的嵌入式数据库） | 持久化 Program |
| 进程通信 | Pipe / 进程 | Java 调用 C++ 反编译引擎 |
| Python 桥接 | JPype | PyGhidra 调用 JVM |

### 1.3 架构分层

```
┌─────────────────────────────────────────────────────────────┐
│  用户界面层 (UI)                                              │
│  CodeBrowser / Decompiler / FunctionGraph / ScriptManager    │
├─────────────────────────────────────────────────────────────┤
│  功能模块层 (Features)                                        │
│  Base / Decompiler / FunctionGraph / VersionTracking / ...   │
├─────────────────────────────────────────────────────────────┤
│  核心框架层 (Framework)                                       │
│  Project(Plugin) / SoftwareModeling / DB / Docking / ...     │
├─────────────────────────────────────────────────────────────┤
│  处理器层 (Processors)                                        │
│  x86 / ARM / MIPS / RISC-V / ...  (Sleigh 描述)              │
├─────────────────────────────────────────────────────────────┤
│  原生引擎层 (Native)                                          │
│  Decompiler C++ Engine                                       │
└─────────────────────────────────────────────────────────────┘
```

---

## 二、构建系统与项目结构

### 2.1 顶层目录

```
ghidra/
├── build.gradle              # 根构建脚本
├── settings.gradle           # 包含所有子模块
├── DevGuide.md               # 开发者指南
├── Ghidra/                   # 主源码
│   ├── Framework/            # 基础框架
│   ├── Features/             # 功能特性
│   ├── Processors/           # 处理器定义
│   ├── Debug/                # 调试器
│   ├── Extensions/           # 扩展示例
│   ├── Configurations/       # 工具配置
│   ├── Test/                 # 测试
│   └── RuntimeScripts/       # 运行时脚本
├── GhidraBuild/              # 构建工具模块
├── GhidraDocs/               # 文档
├── GPL/                      # GPL 独立模块
└── gradle/                   # Gradle 共享脚本
```

### 2.2 settings.gradle 的模块组织

```groovy
apply from: "gradle/support/settingsUtil.gradle"

includeProjects('Ghidra/Dev')
includeProjects('Ghidra/Debug')
includeProjects('Ghidra/Extensions')
includeProjects('Ghidra/Framework')
includeProjects('Ghidra/Features')
includeProjects('Ghidra/Configurations')
includeProjects('Ghidra/Processors')
includeProjects('Ghidra/Test')
includeProjects('GPL')

// 支持模块
includeProject('decompile', 'Ghidra/Features/Decompiler/src', true)
includeProject('LaunchSupport', 'GhidraBuild', true)
```

`includeProjects` 是 Ghidra 自定义的 Gradle 函数，会递归扫描目录下的模块。每个 Ghidra 模块通常包含：

```
ModuleName/
├── build.gradle
├── Module.manifest
├── certification.manifest
└── src/main/java/...
```

### 2.3 常用 Gradle 任务

```bash
# 下载依赖
gradle -I gradle/support/fetchDependencies.gradle

# 准备开发环境
gradle prepdev

# 构建本地发布包
gradle buildGhidra

# 构建原生组件（C++ 反编译器）
gradle buildNatives

# 编译 Sleigh 文件
gradle sleighCompile

# 运行测试
gradle unitTestReport
```

### 2.4 Module.manifest

每个模块有一个 `Module.manifest` 文件，声明模块元数据，例如：

```
Module Name: Toy
Module Author: NSA
Module Description: Toy example processor
Module Version: 1.0
```

Ghidra 启动时会读取这些 manifest 来构建模块列表。

---

## 三、Framework 基础框架层

`Ghidra/Framework/` 是所有上层功能的基础。它包含 10 个子模块：

| 模块 | 核心职责 |
|------|---------|
| `Generic` | 通用工具类、集合、IO、字符串、数学工具 |
| `Utility` | 系统工具、异常处理、任务监控等 |
| `DB` | 嵌入式数据库引擎 |
| `SoftwareModeling` | 程序模型、地址、指令、函数、数据类型 |
| `Project` | 项目、工具、插件生命周期、事件系统 |
| `Docking` | 可停靠窗口 GUI 框架 |
| `Gui` | 通用 Swing 组件 |
| `Graph` | 图数据结构与可视化基础 |
| `Help` | 帮助文档系统 |
| `Emulation` / `Pty` / `FileSystem` | 模拟执行、伪终端、文件系统抽象 |

### 3.1 Generic / Utility：工具箱

这两个模块存放了大量基础工具类，例如：

- `ghidra.util.Msg`：日志输出
- `ghidra.util.SystemUtilities`：系统判断
- `ghidra.util.task.TaskMonitor`：任务进度与取消
- `ghidra.util.classfinder.ClassSearcher`：类扫描器（发现 Plugin、Analyzer）
- `generic.util.PathUtilities`：路径工具

`ClassSearcher` 特别重要：Ghidra 的插件、分析器、加载器很多都是运行时通过类扫描自动发现的。它依赖 `ExtensionPoint` 标记接口。

### 3.2 DB：Ghidra 的嵌入式数据库

Ghidra 没有使用 SQLite 或 H2，而是自己实现了一个**面向记录的嵌入式数据库**。原因：

1. 需要支持**大文件增量加载**
2. 需要**细粒度事务**
3. 需要**地址到记录的快速映射**
4. 需要**版本升级机制**

#### 3.2.1 核心类

源码位置：`Ghidra/Framework/DB/src/main/java/db/`

| 类 | 作用 |
|----|------|
| `DBHandle` | 数据库句柄，打开/关闭数据库 |
| `Database` | 数据库实例 |
| `Table` | 数据表，提供增删改查 |
| `Schema` | 表结构定义（字段类型、名称） |
| `DBRecord` | 一条记录 |
| `RecordIterator` | 记录迭代器 |
| `Field` | 字段抽象（IntField、LongField、StringField 等） |
| `IndexTable` / `BTreeNode` | B+ 树索引 |
| `BufferMgr` / `LocalBufferFile` | 文件缓冲管理 |
| `Transaction` | 事务 |

#### 3.2.2 Schema 定义表结构

```java
Schema schema = new Schema(0, "KeyField", 
    new Field[] { 
        StringField.INSTANCE, 
        IntField.INSTANCE, 
        LongField.INSTANCE 
    },
    new String[] { "Name", "Type", "Offset" });
```

每个表有一个主键字段（Key Field），其他字段可以是：

- `BooleanField`、`ByteField`、`ShortField`、`IntField`、`LongField`
- `StringField`（变长）
- `BinaryField`（二进制数据）
- `FixedField10`（定长 10 字节）等

#### 3.2.3 B+ 树索引

Ghidra 使用 B+ 树组织记录：

```
        [InteriorNode]
       /      |      \
 [LeafNode] [LeafNode] [LeafNode]
   记录       记录       记录
```

关键类：

- `InteriorNode`：内部节点，存储 key 范围和子节点指针
- `RecordNode`：叶子节点，存储实际记录
- `NodeMgr`：节点管理器，负责缓存和回收

这种结构让 Ghidra 可以：

- 按地址范围快速迭代（比如 `getInstructions(start, end)`）
- 支持大量记录而不全部加载到内存

#### 3.2.4 事务机制

```java
int txId = program.startTransaction("Rename function");
try {
    function.setName("new_name", SourceType.USER_DEFINED);
} finally {
    program.endTransaction(txId, true); // true = commit
}
```

所有对 Program 的修改都必须在事务中完成。事务支持嵌套，最终由最外层提交或回滚。

### 3.3 Project 模块：插件与工具

源码位置：`Ghidra/Framework/Project/src/main/java/ghidra/framework/`

#### 3.3.1 核心概念

| 概念 | 含义 |
|------|------|
| `Project` | Ghidra 项目，包含多个 Program 文件 |
| `Tool` | 一个工具窗口，如 CodeBrowser |
| `PluginTool` | 插件容器，管理插件、服务、事件 |
| `Plugin` | 一个功能插件 |
| `PluginEvent` | 插件间通信事件 |
| `Service` | 插件提供的服务接口 |

#### 3.3.2 PluginTool 的职责

`PluginTool` 是工具窗口的核心：

```java
public abstract class PluginTool extends AbstractDockingTool {
    private ServiceManager serviceMgr;
    private OptionsManager optionsMgr;
    private PluginManager pluginMgr;
    private EventManager eventMgr;
    private ToolTaskManager taskMgr;
    // ...
}
```

它内部有多个管理器：

- `ServiceManager`：管理插件提供的服务
- `PluginManager`：管理插件生命周期
- `EventManager`：分发插件事件
- `ToolTaskManager`：管理后台任务

### 3.4 Docking：可停靠 GUI 框架

源码位置：`Ghidra/Framework/Docking/src/main/java/docking/`

Ghidra 的主界面由可拖拽停靠的面板组成：

| 类 | 作用 |
|----|------|
| `DockingWindowManager` | 管理所有窗口和面板 |
| `ComponentProvider` | 一个可停靠面板的基类 |
| `DockingAction` | 菜单/工具栏动作 |
| `RootNode` / `SplitNode` / `WindowNode` | 窗口布局树节点 |

每个面板（如反编译窗口、函数列表）都继承 `ComponentProvider`，可以在主窗口内拖拽、拆分、悬浮。

---

## 四、程序模型：Program 的五脏六腑

`Program` 是 Ghidra 最核心的抽象，代表一个被分析的二进制程序。

源码位置：

```
Ghidra/Framework/SoftwareModeling/src/main/java/ghidra/program/model/listing/Program.java
Ghidra/Framework/SoftwareModeling/src/main/java/ghidra/program/database/ProgramDB.java
```

### 4.1 Program 接口

```java
public interface Program extends DomainObject, ProgramArchitecture, DataTypeStore {
    Listing getListing();
    Memory getMemory();
    SymbolTable getSymbolTable();
    FunctionManager getFunctionManager();
    ReferenceManager getReferenceManager();
    DataTypeManager getDataTypeManager();
    // ...
}
```

`Program` 继承自 `DomainObject`，说明它是 Ghidra 中一种可被打开、编辑、保存的领域对象。

### 4.2 ProgramDB：Program 的数据库实现

```java
public class ProgramDB extends DomainObjectAdapterDB implements Program, ChangeManager {
    static final int DB_VERSION = 33;
    
    private CodeManager codeMgr;
    private MemoryMapDB memoryMap;
    private SymbolManager symbolTable;
    private FunctionManagerDB functionMgr;
    private ReferenceManager referenceMgr;
    private DataTypeManagerDB dataTypeMgr;
    // ...
}
```

`ProgramDB` 内部聚合了多个 **Manager**，每个 Manager 负责一块数据：

| Manager | 负责数据 |
|---------|---------|
| `CodeManager` | 指令（Instruction）和数据（Data） |
| `MemoryMapDB` | 内存块 |
| `SymbolManager` | 符号表 |
| `FunctionManagerDB` | 函数 |
| `ReferenceManager` | 交叉引用 |
| `DataTypeManagerDB` | 数据类型 |
| `BookmarkManager` | 书签 |
| `TreeManager` | 程序树（片段/模块组织） |
| `RelocationManager` | 重定位信息 |

### 4.3 DomainObject 与变更通知

`DomainObject` 是可编辑对象的根接口：

```java
public interface DomainObject extends DomainObjectListener, Closeable {
    String getName();
    boolean isChanged();
    void addListener(DomainObjectListener listener);
    void removeListener(DomainObjectListener listener);
    int startTransaction(String description);
    void endTransaction(int transactionID, boolean commit);
}
```

当 Program 的数据改变时，会发出 `DomainObjectEvent`，例如：

- `PROGRAMActivated`
- `FUNCTION_ADDED`
- `SYMBOL_ADDED`
- `CODEUNIT_REMOVED`

插件通过监听这些事件来同步界面状态。

### 4.4 Listing：代码清单

`Listing` 是访问代码单元（指令/数据）的入口。

源码位置：

```
Ghidra/Framework/SoftwareModeling/src/main/java/ghidra/program/model/listing/Listing.java
Ghidra/Framework/SoftwareModeling/src/main/java/ghidra/program/database/ListingDB.java
```

```java
public interface Listing {
    CodeUnit getCodeUnitAt(Address addr);
    CodeUnit getCodeUnitContaining(Address addr);
    Instruction getInstructionAt(Address addr);
    Data getDataAt(Address addr);
    Function getFunctionAt(Address addr);
    Function getFunctionContaining(Address addr);
    CodeUnitIterator getCodeUnits(boolean forward);
}
```

`ListingDB` 内部委托给 `CodeManager`：

```java
class ListingDB implements Listing {
    private CodeManager codeMgr;
    private TreeManager treeMgr;
    private FunctionManager functionMgr;

    @Override
    public Instruction getInstructionAt(Address addr) {
        return codeMgr.getInstructionAt(addr);
    }
}
```

### 4.5 CodeManager：指令与数据的管理

源码位置：

```
Ghidra/Framework/SoftwareModeling/src/main/java/ghidra/program/database/code/CodeManager.java
Ghidra/Framework/SoftwareModeling/src/main/java/ghidra/program/database/code/InstructionDB.java
Ghidra/Framework/SoftwareModeling/src/main/java/ghidra/program/database/code/DataDB.java
```

`CodeManager` 管理程序中的所有代码单元：

```java
public class CodeManager implements ProgramDBModule {
    private DBHandle dbHandle;
    private InstDBAdapter instAdapter;
    private DataDBAdapter dataAdapter;
    private CodeUnitCache codeUnitCache;
    // ...
}
```

指令 `InstructionDB` 和数据 `DataDB` 都是 `CodeUnitDB` 的子类。

#### 4.5.1 指令的存储

每条指令在数据库中对应一条记录，包含：

- 地址（key）
- 长度
- 指令原型 ID
- 流覆盖信息
- 注释
- 引用列表

反汇编时：

1. `Disassembler` 读取内存字节
2. 用 `SleighLanguage` 解析出 `SleighInstructionPrototype`
3. 把解析结果写入 `CodeManager`

### 4.6 Memory：内存模型

源码位置：

```
Ghidra/Framework/SoftwareModeling/src/main/java/ghidra/program/model/mem/Memory.java
Ghidra/Framework/SoftwareModeling/src/main/java/ghidra/program/database/mem/MemoryMapDB.java
```

```java
public interface Memory extends AddressSetView {
    Program getProgram();
    MemoryBlock getBlock(Address addr);
    MemoryBlock[] getBlocks();
    boolean contains(Address addr);
    byte getByte(Address addr) throws MemoryAccessException;
    int getBytes(Address addr, byte[] dest) throws MemoryAccessException;
    AddressSetView getLoadedAndInitializedAddressSet();
}
```

#### 4.6.1 内存块类型

`Memory` 接口注释中说明了几种块类型：

| 类型 | 说明 |
|------|------|
| **Initialized** | 有初始数据的块，来自文件或输入流 |
| **Uninitialized** | 未初始化的块，数据未知 |
| **Byte-Mapped** | 字节映射到另一个内存区域 |
| **Bit-Mapped** | 位映射到另一个内存区域 |
| **Overlay** | 覆盖块，用于表示同一物理地址的不同执行上下文 |

#### 4.6.2 MemoryMapDB 实现

```java
public class MemoryMapDB implements Memory, ProgramDBModule {
    private ProgramDB program;
    private AddressMapDB addrMap;
    private MemoryMapDBAdapter adapter;
    private List<MemoryBlockDB> blocks;
    private DataConverter defaultEndian;
    // ...
}
```

内存块按起始地址排序，查找时二分定位。

#### 4.6.3 代码示例：遍历内存块

```java
Memory memory = program.getMemory();
for (MemoryBlock block : memory.getBlocks()) {
    println("块: " + block.getName() 
        + " 范围: " + block.getStart() + " - " + block.getEnd()
        + " 执行: " + block.isExecute()
        + " 写入: " + block.isWrite()
        + " 读取: " + block.isRead());
}
```

### 4.7 SymbolTable：符号表

源码位置：

```
Ghidra/Framework/SoftwareModeling/src/main/java/ghidra/program/model/symbol/SymbolTable.java
Ghidra/Framework/SoftwareModeling/src/main/java/ghidra/program/database/symbol/SymbolManager.java
```

```java
public interface SymbolTable {
    Symbol createLabel(Address addr, String name, SourceType source);
    Symbol getSymbol(long id);
    Symbol getPrimarySymbol(Address addr);
    SymbolIterator getSymbols(Address addr);
    SymbolIterator getSymbolIterator(boolean forward);
    Namespace getNamespace(long id);
}
```

符号特点：

- 一个地址可以有多个符号
- 同一时刻只有一个 **Primary Symbol**
- 符号可以属于某个 `Namespace`（函数、类、库）
- 符号类型包括：LABEL、FUNCTION、CLASS、NAMESPACE、LIBRARY 等

### 4.8 ReferenceManager：交叉引用

源码位置：

```
Ghidra/Framework/SoftwareModeling/src/main/java/ghidra/program/model/symbol/ReferenceManager.java
Ghidra/Framework/SoftwareModeling/src/main/java/ghidra/program/database/references/ReferenceDBManager.java
```

交叉引用（XREF）是逆向分析的核心：

```java
public interface ReferenceManager {
    Reference addMemoryReference(Address fromAddr, Address toAddr,
        RefType refType, SourceType sourceType, int opIndex);
    Reference[] getReferencesFrom(Address fromAddr);
    Reference[] getReferencesTo(Address toAddr);
}
```

引用类型 `RefType` 包括：

- `FLOW`（控制流）
- `DATA`（数据引用）
- `CALL`（调用）
- `JUMP`（跳转）
- `READ` / `WRITE`（读写）

### 4.9 FunctionManager：函数管理

源码位置：

```
Ghidra/Framework/SoftwareModeling/src/main/java/ghidra/program/model/listing/FunctionManager.java
Ghidra/Framework/SoftwareModeling/src/main/java/ghidra/program/database/function/FunctionManagerDB.java
```

```java
public interface FunctionManager {
    Function createFunction(String name, Address entry, AddressSetView body, SourceType source);
    Function getFunctionAt(Address entryPoint);
    Function getFunctionContaining(Address addr);
    FunctionIterator getFunctions(boolean forward);
    int getFunctionCount();
}
```

函数对象 `Function` 包含：

- 入口点
- 函数体（地址集合）
- 参数和返回值
- 调用约定
- 栈帧
- 是否 thunk、inline、noreturn

### 4.10 DataTypeManager：数据类型管理

源码位置：

```
Ghidra/Framework/SoftwareModeling/src/main/java/ghidra/program/model/data/DataTypeManager.java
Ghidra/Framework/SoftwareModeling/src/main/java/ghidra/program/database/data/DataTypeManagerDB.java
```

Ghidra 内置丰富的数据类型系统：

- 基本类型：`byte`、`word`、`dword`、`qword`、`float`、`double`
- 指针：`Pointer32`、`Pointer64`
- 数组：`Array`
- 结构体：`Structure`
- 联合体：`Union`
- 枚举：`Enum`
- 函数定义：`FunctionDefinition`
- 类型定义：`TypeDef`

---

## 五、地址空间模型

Ghidra 的地址不是简单整数，而是 `Address` 对象，由**地址空间 + 偏移**组成。

### 5.1 Address 接口

源码位置：

```
Ghidra/Framework/SoftwareModeling/src/main/java/ghidra/program/model/address/Address.java
Ghidra/Framework/SoftwareModeling/src/main/java/ghidra/program/model/address/GenericAddress.java
```

```java
public interface Address extends Comparable<Address> {
    Address NO_ADDRESS = new SpecialAddress("NO ADDRESS");
    char SEPARATOR_CHAR = ':';
    String SEPARATOR = ":";

    Address getNewAddress(long byteOffset);
    AddressSpace getAddressSpace();
    long getOffset();
    Address add(long delta);
    Address next();
    boolean hasSameAddressSpace(Address addr);
}
```

### 5.2 AddressSpace 接口

源码位置：

```
Ghidra/Framework/SoftwareModeling/src/main/java/ghidra/program/model/address/AddressSpace.java
Ghidra/Framework/SoftwareModeling/src/main/java/ghidra/program/model/address/GenericAddressSpace.java
```

```java
public interface AddressSpace extends Comparable<AddressSpace> {
    int TYPE_CONSTANT = 0;
    int TYPE_RAM = 1;
    int TYPE_CODE = 2;
    int TYPE_UNIQUE = 3;
    int TYPE_REGISTER = 4;
    int TYPE_STACK = 5;
    int TYPE_JOIN = 6;
    int TYPE_OTHER = 7;
    int TYPE_EXTERNAL = 10;
    int TYPE_VARIABLE = 11;

    String getName();
    int getSpaceID();
    int getSize();
    int getAddressableUnitSize();
    boolean isRegisterSpace();
    boolean isStackSpace();
    boolean isMemorySpace();
}
```

### 5.3 地址空间类型详解

| 类型 | 名称 | 用途 |
|------|------|------|
| `RAM` | 物理内存 | 程序加载后的内存镜像 |
| `REGISTER` | 寄存器 | CPU 寄存器 |
| `STACK` | 栈 | 函数栈帧，基于栈指针/帧指针 |
| `UNIQUE` | 唯一临时空间 | 反编译器内部临时变量 |
| `CONSTANT` | 常量 | 立即数 |
| `JOIN` | 拼接 | 用于表示由多个寄存器拼接的变量 |
| `EXTERNAL` | 外部 | 外部库函数/数据 |
| `VARIABLE` | 变量 | 函数局部变量命名空间 |
| `OTHER` | 其他 | 未加载到内存的文件数据、调试信息 |

### 5.4 AddressFactory

`AddressFactory` 负责创建和管理一个 Program 的所有地址空间：

```java
public interface AddressFactory {
    AddressSpace getDefaultAddressSpace();
    AddressSpace[] getAddressSpaces();
    AddressSpace getAddressSpace(String name);
    Address getAddress(String addrString);
    Address getAddress(long offset);
}
```

### 5.5 OverlayAddressSpace 与 SegmentedAddressSpace

- **OverlayAddressSpace**：覆盖空间。当同一物理地址在不同上下文中有不同含义时使用（例如共享库重定位、bank switching）。
- **SegmentedAddressSpace**：分段空间。用于 x86 实模式等分段内存模型。

### 5.6 代码示例：地址操作

```java
// 获取默认地址空间
AddressSpace ram = program.getAddressFactory().getDefaultAddressSpace();

// 创建地址
Address addr = ram.getAddress(0x00401000);
println(addr);  // 输出: 00401000

// 地址加减
Address next = addr.add(4);
println(next);  // 输出: 00401004

// 跨空间比较
Address regAddr = program.getRegister("eax").getAddress();
println("寄存器地址: " + regAddr);  // 输出: REGISTER:0x0 或类似
```

---

## 六、P-code：统一的中间表示

P-code 是 Ghidra 设计的**处理器无关中间表示（IR）**。所有处理器指令先被 Sleigh 翻译成 P-code，后续分析、反编译都基于 P-code。

### 6.1 为什么需要 P-code

假设没有 P-code：

- x86 的 `mov eax, ebx` 和 ARM 的 `mov r0, r1` 是完全不同的对象
- 反编译器需要为每种处理器写一套分析逻辑

有了 P-code：

- x86 `mov eax, ebx` → `COPY REGISTER:eax, REGISTER:ebx`
- ARM `mov r0, r1` → `COPY REGISTER:r0, REGISTER:r1`
- 反编译器只处理 `COPY` 一种操作

### 6.2 PcodeOp 类

源码位置：

```
Ghidra/Framework/SoftwareModeling/src/main/java/ghidra/program/model/pcode/PcodeOp.java
```

```java
public class PcodeOp {
    public static final int UNIMPLEMENTED = 0;
    public static final int COPY = 1;
    public static final int LOAD = 2;
    public static final int STORE = 3;
    public static final int BRANCH = 4;
    public static final int CBRANCH = 5;
    public static final int BRANCHIND = 6;
    public static final int CALL = 7;
    public static final int CALLIND = 8;
    public static final int CALLOTHER = 9;
    public static final int RETURN = 10;
    public static final int INT_EQUAL = 11;
    public static final int INT_NOTEQUAL = 12;
    public static final int INT_ADD = 19;
    public static final int INT_SUB = 20;
    // ... 更多
}
```

### 6.3 P-code 三地址码形式

每条 P-code 操作包含：

- **opcode**：操作码
- **output**：输出 Varnode（可选）
- **inputs**：输入 Varnode 数组

例如：

```
INT_ADD dst, src1, src2   // dst = src1 + src2
COPY dst, src             // dst = src
LOAD dst, space, ptr      // dst = *(space + ptr)
STORE space, ptr, val     // *(space + ptr) = val
CBRANCH cond, dest        // if (cond) goto dest
CALL dest                 // call dest
```

### 6.4 Varnode

`Varnode` 是 P-code 中的操作数，由**地址空间 + 偏移 + 大小**组成：

```java
public class Varnode {
    private Address address;
    private int size;
    
    public Address getAddress();
    public int getSize();
    public boolean isRegister();
    public boolean isConstant();
    public boolean isUnique();
    public boolean isAddrTied();
}
```

Varnode 示例：

```
REGISTER:eax:4    // 4 字节的 eax 寄存器
RAM:0x401000:4    // 内存地址 0x401000 的 4 字节数据
CONST:0x5:4       // 常量 5
UNIQUE:0x1000:8   // 反编译器临时变量
```

### 6.5 从指令获取 P-code

```java
Instruction inst = program.getListing().getInstructionAt(addr);
PcodeOp[] ops = inst.getPcode();
for (PcodeOp op : ops) {
    println("Op: " + op);
}
```

### 6.6 P-code 在分析中的作用

几乎所有高级分析都基于 P-code：

- **常量传播**：追踪常量 Varnode 的流动
- **数据流分析**：def-use 链
- **反编译**：构建 SSA、识别变量、恢复控制流
- **模拟执行**：P-code 可以直接被解释执行

---

## 七、Sleigh 处理器描述语言

Sleigh 是 Ghidra 最强大的设计之一。它用一套声明式语言描述：

1. 处理器的寄存器和内存空间
2. 指令的位编码模式
3. 指令的汇编文本格式
4. 指令对应的 P-code 语义

### 7.1 处理器模块结构

以 `x86` 为例：

```
Ghidra/Processors/x86/data/languages/
├── x86.ldefs          # 语言定义清单（XML）
├── x86.slaspec        # 变体规格文件
├── x86.sinc           # 主 Sleigh 源文件
├── x86.pspec          # 处理器规格（内存块、寄存器别名等）
├── x86win.cspec       # Windows 编译器调用约定
├── x86gcc.cspec       # GCC 调用约定
└── x86.sla            # 编译后的二进制（运行时使用）
```

### 7.2 .ldefs 文件

```xml
<language processor="x86"
          endian="little"
          size="32"
          variant="default"
          version="4.9"
          slafile="x86.sla"
          processorspec="x86.pspec"
          id="x86:LE:32:default">
  <description>Intel/AMD 32-bit x86</description>
  <compiler name="Visual Studio" spec="x86win.cspec" id="windows"/>
  <compiler name="gcc" spec="x86gcc.cspec" id="gcc"/>
</language>
```

语言 ID 格式：`processor:endian:size:variant`

### 7.3 Sleigh 源文件结构

一个 `.slaspec` 或 `.sinc` 文件通常包含：

```sleigh
// 1. 头定义：字节序、对齐、字长
define endian=little;
define alignment=1;

// 2. 地址空间
define space ram type=ram_space size=4 default;
define space register type=register_space size=2;

// 3. 寄存器定义
define register offset=0x1000 size=4 [ eax ebx ecx edx ... ];

// 4. Token 定义（指令位字段）
define token instr(32)
    op = (0, 7)
    reg = (16, 19)
    imm = (0, 31)
;

// 5. 变量绑定
attach variables [ reg ] [ eax ebx ecx edx ... ];

// 6. 指令定义
:mov reg, imm is op=0xB8 & reg & imm {
    reg = imm;
}
```

### 7.4 Toy 处理器完整示例

源码位置：

```
Ghidra/Processors/Toy/data/languages/toy_le.slaspec
Ghidra/Processors/Toy/data/languages/toy.sinc
Ghidra/Processors/Toy/data/languages/toyInstructions.sinc
```

#### toy_le.slaspec

```sleigh
@define ENDIAN "little"
@define SIZE "4"
@define DATA_SPACE "ram"

@include "toy.sinc"
@include "toyInstructions.sinc"
```

#### toy.sinc

```sleigh
# 定义地址空间
define space ram type=ram_space size=$(SIZE) wordsize=1 default;
define space register type=register_space size=2;

# 定义寄存器
define register offset=0x1000 size=$(SIZE) [
    r0 r1 r2 r3 r4 r5 r6 r7
    r8 r9 r10 r11 r12 sp lr pc
];

# 状态寄存器
define register offset=0x1100 size=1 [ C Z N V ];
```

#### toyInstructions.sinc

```sleigh
# 定义 16 位指令 token
define token instr(16)
    op1215 = (12, 15)
    op0811 = (8, 11)
    rs = (4, 7)
    rt = (0, 3)
;

# 把 rs/rt 字段绑定到寄存器名
attach variables [ rs rt ] [
    r0 r1 r2 r3 r4 r5 r6 r7
    r8 r9 r10 r11 r12 sp lr pc
];

# 定义 add 指令
:add rs, rt is op1215=0xc & op0811=0x0 & rs & rt {
    rs = rs + rt;
}

# 定义 load 指令
:load rs, [rt] is op1215=0xd & op0811=0x6 & rs & rt {
    rs = *[ram]:$(SIZE) rt;
}

# 定义条件分支
:brcc Rel8 is op1215=0xe & Rel8 & CC {
    if (CC) goto Rel8;
}
```

### 7.5 Sleigh 关键语法详解

#### 7.5.1 Token

`token` 定义指令的位字段：

```sleigh
define token instr(16)
    op = (12, 15)      # 位 12-15
    rs = (4, 7)        # 位 4-7
    imm = (0, 7)       # 位 0-7
    simm = (0, 7) signed  # 有符号立即数
;
```

#### 7.5.2 attach variables

把位字段和寄存器名绑定：

```sleigh
attach variables [ rs rt ] [ r0 r1 r2 ... pc ];
```

这样 `rs=0` 表示 `r0`，`rs=15` 表示 `pc`。

#### 7.5.3 Constructor（构造器）

每条指令是一个构造器：

```sleigh
:mnemonic operands is bitpattern { semantics }
```

- `:` 左边是汇编显示部分
- `is` 右边是匹配模式
- `{}` 内部是 P-code 语义

#### 7.5.4 export

`export` 用于把子构造器的值导出给父构造器使用：

```sleigh
Imm8: "#"^imm is imm { export *[const]:1 imm; }

:add rs, Imm8 is op=0x10 & rs & Imm8 {
    rs = rs + Imm8;
}
```

#### 7.5.5 macro

```sleigh
macro resultflags(result) {
    N = result s< 0;
    Z = result == 0;
}
```

宏用于复用一段 P-code。

#### 7.5.6 pcodeop

对于无法用语义表达的特殊操作，可以声明 `pcodeop`：

```sleigh
define pcodeop syscall;
:syscall is op=0xFF { syscall(); }
```

### 7.6 Sleigh 编译与加载

#### 7.6.1 编译过程

```
.slaspec / .sinc  --(sleigh compiler)-->  .sla  --(Ghidra runtime)-->  SleighLanguage
```

Ghidra 启动时会扫描 `Processors/*/data/languages/*.sla` 文件。

#### 7.6.2 Java 加载过程

```java
// SleighLanguageDescription 读取 .ldefs 文件
SleighLanguageDescription desc = ...;

// SleighLanguage 加载 .sla 文件
SleighLanguage language = new SleighLanguage(desc);

// 创建地址工厂、寄存器、决策树
AddressFactory af = language.getAddressFactory();
DecisionNode root = language.getRootDecisionNode();
```

### 7.7 反汇编流程

1. 用户或分析器请求反汇编地址 `addr`
2. `Disassembler` 从 `Memory` 读取字节
3. 用 `SleighLanguage` 的决策树匹配构造器
4. 生成 `SleighInstructionPrototype`
5. 把 `InstructionDB` 写入 `CodeManager`

---

## 八、反编译器架构

反编译器是 Ghidra 最复杂的子系统，由 Java 层和 C++ 引擎共同组成。

### 8.1 两层架构

| 层级 | 语言 | 位置 | 职责 |
|------|------|------|------|
| Java API 层 | Java | `Ghidra/Features/Decompiler/src/main/java/ghidra/app/decompiler/` | 提供 API、管理进程、渲染结果 |
| C++ 引擎层 | C++ | `Ghidra/Features/Decompiler/src/decompile/cpp/` | 执行实际反编译算法 |

### 8.2 Java 层核心类

| 类 | 作用 |
|----|------|
| `DecompInterface` | 反编译入口 |
| `DecompileProcess` | 管理 C++ 子进程 |
| `DecompileCallback` | 处理 C++ 引擎的回调查询 |
| `DecompileResults` | 反编译结果封装 |
| `DecompileOptions` | 反编译选项 |
| `ClangTokenGroup` | C 代码语法树根节点 |
| `ClangFunction` / `ClangStatement` / `ClangVariableToken` | 语法树节点 |
| `HighFunction` | 高级函数表示（含 Varnode、P-code、结构） |

### 8.3 DecompInterface 使用示例

```java
DecompInterface ifc = new DecompInterface();
ifc.setOptions(new DecompileOptions());
ifc.openProgram(program);

DecompileResults res = ifc.decompileFunction(func, 60 * 1000, monitor);
if (res.decompileCompleted()) {
    String cCode = res.getDecompiledFunction().getC();
    println(cCode);
}
```

### 8.4 DecompInterface 内部实现

```java
public class DecompInterface {
    protected Program program;
    protected SleighLanguage pcodelanguage;
    protected DecompileProcess decompProcess;
    protected DecompileCallback decompCallback;
    protected DecompileOptions options;
    // ...
}
```

- `openProgram()`：启动 C++ 子进程，传入程序信息
- `decompileFunction()`：发送反编译请求，等待 C++ 返回
- C++ 引擎在需要查询数据库时会回调 Java 的 `DecompileCallback`

### 8.5 C++ 引擎核心文件

| 文件 | 作用 |
|------|------|
| `architecture.cc` | 架构初始化，加载语言规范 |
| `funcdata.cc` | 函数数据（Funcdata） |
| `database.cc` / `database_ghidra.cc` | 数据库访问、类型查询 |
| `pcodeop.cc` / `varnode.cc` | P-code 操作和变量节点 |
| `coreaction.cc` | 核心反编译变换动作 |
| `block.cc` / `blockaction.cc` | 控制流图、结构恢复 |
| `type.cc` / `typeop.cc` | 类型推断与传播 |
| `printc.cc` | C 代码打印 |
| `comment.cc` / `comment_ghidra.cc` | 注释处理 |

### 8.6 反编译流程详解

```
1. 输入：函数入口地址
2. 从 CodeManager 获取函数体内的所有指令
3. 每条指令通过 Sleigh 翻译成 P-code
4. 构建控制流图（CFG）
5. 数据流分析：
   - 构建 SSA（静态单赋值）形式
   - 常量传播
   - 复制传播
   - 死代码消除
6. 变量识别：
   - 把 Varnode 聚合成局部变量
   - 识别参数和返回值
   - 识别栈变量
7. 类型推断：
   - 根据指针使用推断结构体/数组
   - 传播数据类型
8. 控制流结构恢复：
   - 识别 if/else
   - 识别 while/for/do-while
   - 识别 switch/case
   - 识别 break/continue
9. 生成 Clang C 语法树
10. Java 层把 Clang 树渲染成带高亮的文本
```

### 8.7 HighFunction

`HighFunction` 是反编译结果的高级表示：

```java
public class HighFunction {
    private Function function;
    private PcodeOp[] pcodeOps;
    private HighSymbol[] localSymbols;
    private HighBlock[] blocks;
    
    public Function getFunction();
    public HighBlock[] getHighBlocks();
    public HighSymbol[] getLocalSymbolMap();
    public PcodeOpAST[] getPcodeOps();
}
```

### 8.8 Clang 语法树

反编译后的 C 代码不是简单字符串，而是一棵语法树：

```java
ClangTokenGroup root = results.getCCodeMarkup();
// root
//   ├── ClangFunction
//   │     ├── ClangVariableDecl
//   │     ├── ClangStatement
//   │     │     ├── ClangVariableToken
//   │     │     ├── ClangOpToken
//   │     │     └── ClangSyntaxToken
```

每个 `ClangToken` 都关联到对应的 `Varnode` 或 `Address`，所以点击反编译代码可以同步跳转到反汇编位置。

### 8.9 反编译器与 P-code 的关系

反编译器不直接读汇编指令，而是读 P-code。这带来巨大好处：

- **处理器无关**：同一套反编译算法适用于所有 Sleigh 描述的处理器
- **精确语义**：P-code 消除了汇编的语法糖，保留精确数据流
- **可模拟**：P-code 可以直接被解释执行

---

## 九、Analyzer 自动分析框架

Analyzer 是 Ghidra 自动分析的插件化单元。

### 9.1 Analyzer 接口

源码位置：

```
Ghidra/Features/Base/src/main/java/ghidra/app/services/Analyzer.java
Ghidra/Features/Base/src/main/java/ghidra/app/plugin/core/analysis/AbstractAnalyzer.java
```

```java
public interface Analyzer extends ExtensionPoint {
    String getName();
    AnalyzerType getAnalysisType();
    boolean canAnalyze(Program program);
    boolean getDefaultEnablement(Program program);
    AnalysisPriority getPriority();
    boolean supportsOneTimeAnalysis();
    
    boolean added(Program program, AddressSetView set, 
                  TaskMonitor monitor, MessageLog log) throws CancelledException;
    boolean removed(Program program, AddressSetView set,
                    TaskMonitor monitor, MessageLog log) throws CancelledException;
    void analysisEnded(Program program);
    
    void registerOptions(Options options, Program program);
    void optionsChanged(Options options, Program program);
}
```

### 9.2 AnalyzerType

```java
public enum AnalyzerType {
    BYTE_ANALYZER,
    INSTRUCTION_ANALYZER,
    DATA_ANALYZER,
    FUNCTION_ANALYZER,
    FUNCTION_MODIFIERS_ANALYZER,
    FUNCTION_SIGNATURES_ANALYZER,
    SYMBOL_REFERENCE_ANALYZER
}
```

### 9.3 分析器调度

`AutoAnalysisManager` 负责调度所有 Analyzer：

```java
public class AutoAnalysisManager {
    public static AutoAnalysisManager getAnalysisManager(Program program);
    public void reAnalyzeAll(AddressSetView set);
    public void waitForAnalysis(AddressSetView set, TaskMonitor monitor);
    public void scheduleOneTimeAnalysis(Analyzer analyzer, AddressSetView set);
}
```

调度策略：

1. 按 `AnalysisPriority` 排序
2. 按 `AnalyzerType` 分阶段运行
3. 每个 Analyzer 的 `added()` 处理新增或变更的范围
4. 支持增量分析：只分析变化的部分

### 9.4 内置 Analyzer 示例

| Analyzer | 作用 |
|----------|------|
| `ConstantPropagationAnalyzer` | 常量传播 |
| `OperandReferenceAnalyzer` | 操作数引用分析 |
| `DataOperandReferenceAnalyzer` | 数据引用分析 |
| `FindNoReturnFunctionsAnalyzer` | 识别不返回函数 |
| `DWARFAnalyzer` | 解析 DWARF 调试信息 |
| `GolangSymbolAnalyzer` | Go 二进制符号分析 |

### 9.5 自定义 Analyzer 示例

```java
import ghidra.app.services.AbstractAnalyzer;
import ghidra.app.services.AnalyzerType;
import ghidra.app.util.importer.MessageLog;
import ghidra.program.model.address.AddressSetView;
import ghidra.program.model.listing.*;
import ghidra.util.exception.CancelledException;
import ghidra.util.task.TaskMonitor;

public class SuspicousCallAnalyzer extends AbstractAnalyzer {

    public SuspicousCallAnalyzer() {
        super("Suspicous Call Finder", 
              "标记调用 LoadLibraryA 的位置", 
              AnalyzerType.FUNCTION_ANALYZER);
    }

    @Override
    public boolean canAnalyze(Program program) {
        return program.getLanguage().getProcessor().toString().equals("x86");
    }

    @Override
    public boolean getDefaultEnablement(Program program) {
        return true;
    }

    @Override
    public boolean added(Program program, AddressSetView set,
                         TaskMonitor monitor, MessageLog log) throws CancelledException {
        Listing listing = program.getListing();
        ReferenceManager rm = program.getReferenceManager();
        
        for (Function f : program.getFunctionManager().getFunctions(set, true)) {
            for (Address addr : f.getBody().getAddresses(true)) {
                Instruction inst = listing.getInstructionAt(addr);
                if (inst == null) continue;
                
                for (Reference ref : inst.getReferencesFrom()) {
                    Symbol sym = program.getSymbolTable().getPrimarySymbol(ref.getToAddress());
                    if (sym != null && sym.getName().equals("LoadLibraryA")) {
                        println("发现可疑调用: " + addr);
                    }
                }
            }
        }
        return true;
    }
}
```

> 类名必须以 `Analyzer` 结尾。

---

## 十、脚本系统

Ghidra 支持 Java 和 Python 脚本。脚本本质上是 Ghidra 在运行时动态加载执行的小程序。

### 10.1 GhidraScript 基类

源码位置：

```
Ghidra/Features/Base/src/main/java/ghidra/app/script/GhidraScript.java
Ghidra/Features/Base/src/main/java/ghidra/program/flatapi/FlatProgramAPI.java
```

```java
public abstract class GhidraScript extends FlatProgramAPI {
    protected Program currentProgram;
    protected Address currentAddress;
    protected ProgramLocation currentLocation;
    protected ProgramSelection currentSelection;
    protected ProgramSelection currentHighlight;
    protected PrintWriter writer;
    protected PrintWriter errorWriter;

    public abstract void run() throws Exception;
    public void println(String message);
    public void print(String message);
    public void popup(String message);
    public boolean askYesNo(String title, String question);
    public String askString(String title, String question);
}
```

### 10.2 脚本生命周期

1. Script Manager 发现脚本文件
2. 根据扩展名选择 `GhidraScriptProvider`
3. 编译/加载脚本类
4. 创建 `GhidraState`，注入当前程序、地址、选择
5. 调用 `run()` 方法
6. 在后台线程中执行

### 10.3 GhidraState

```java
public class GhidraState {
    private Program program;
    private ProgramLocation location;
    private ProgramSelection selection;
    private ProgramSelection highlight;
    // ...
}
```

### 10.4 FlatProgramAPI 常用方法

```java
public class FlatProgramAPI {
    public Address toAddr(long offset);
    public Address toAddr(String addrString);
    public Instruction getInstructionAt(Address address);
    public Function getFunctionAt(Address address);
    public Function getFunctionContaining(Address address);
    public Data createData(Address address, DataType dataType);
    public void disassemble(Address address);
    public void createFunction(Address entry, String name);
    public byte getByte(Address address);
    public int getInt(Address address);
    public long getLong(Address address);
}
```

### 10.5 Java 脚本示例

```java
// 列出所有导出函数
public class ListExportsScript extends GhidraScript {
    public void run() throws Exception {
        SymbolTable st = currentProgram.getSymbolTable();
        for (Symbol s : st.getSymbolIterator(true)) {
            if (s.getSymbolType() == SymbolType.FUNCTION && s.isExternal()) {
                println(s.getName() + " @ " + s.getAddress());
            }
        }
    }
}
```

### 10.6 脚本 Provider

Ghidra 通过 `GhidraScriptProvider` 支持多种脚本语言：

- `JavaScriptProvider`：Java 脚本
- `PyGhidraScriptProvider`：Python3 脚本
- `JythonStubScriptProvider`：Jython（已逐步被 PyGhidra 替代）

---

## 十一、PyGhidra Python 绑定

PyGhidra 是 Ghidra 的现代 Python3 接口，底层通过 JPype 把 Python 调用转发到 JVM。

### 11.1 架构

```
Python Script
     │
     ▼
pyghidra API
     │
     ▼
JPype (JNI)
     │
     ▼
JVM (Ghidra classes)
```

### 11.2 核心入口

```python
import pyghidra

with pyghidra.open_program("/path/to/binary") as program:
    listing = program.getListing()
    func_iter = listing.getFunctions(True)
    for func in func_iter:
        print(func.getName(), func.getEntryPoint())
```

### 11.3 启动 JVM

```python
import pyghidra

pyghidra.start()  # Headless 模式
```

### 11.4 运行 Ghidra 脚本

```python
import pyghidra

pyghidra.run_script(
    script_path="/path/to/script.java",
    binary_path="/path/to/binary",
    project_location="/tmp/ghidra_proj"
)
```

### 11.5 PyGhidra 核心模块

| 文件 | 作用 |
|------|------|
| `core.py` | `open_program`、项目设置 |
| `api.py` | 高层 API：`start`、`open_project`、`analyze` |
| `launcher.py` | JVM 启动器 |
| `script.py` | 脚本运行支持 |
| `converters.py` | Python 与 Java 类型转换 |

### 11.6 Java 类在 Python 中的使用

```python
from ghidra.program.model.listing import Program
from ghidra.program.flatapi import FlatProgramAPI
from ghidra.app.decompiler import DecompInterface

# 可以直接 import Java 类
api = FlatProgramAPI(program)
addr = api.toAddr(0x00401000)
```

---

## 十二、调试器架构

Ghidra 调试器采用**抽象模型 + 后端代理**的分层设计。

### 12.1 核心概念

| 概念 | 说明 |
|------|------|
| `Trace` | 调试轨迹，记录内存、寄存器、线程、断点等历史 |
| `TraceRecorder` | 把目标进程状态记录到 Trace |
| `DebuggerModel` | 调试目标抽象 |
| `DebuggerObjectModel` | 目标对象的树形模型 |
| `TraceManager` | 管理 Trace 生命周期 |

### 12.2 模块结构

```
Ghidra/Debug/
├── Debugger/                    # 主调试器插件
│   └── src/main/java/ghidra/app/plugin/core/debug/
│       ├── gui/                 # 调试界面
│       ├── service/             # 调试服务
│       ├── platform/            # 平台支持
│       └── stack/               # 栈分析
├── Debugger-api/                # 调试器 API
├── Debugger-agent-gdb/          # GDB 后端
├── Debugger-agent-lldb/         # LLDB 后端
├── Debugger-agent-dbgeng/       # Windows 调试引擎
├── Debugger-agent-drgn/         # drgn 后端
├── Debugger-isf/                # 导入/导出
└── Framework-TraceModeling/     # Trace 模型框架
```

### 12.3 后端 Agent

Ghidra 不直接控制被调试进程，而是通过 Agent：

- **GDB Agent**：通过 GDB/MI 协议或 Python API
- **LLDB Agent**：通过 LLDB 的 Python 脚本接口
- **dbgeng Agent**：Windows 调试引擎 COM 接口

Agent 负责：

1. 启动/附加目标进程
2. 接收断点、单步、继续等命令
3. 把目标状态同步到 Ghidra 的 Trace

### 12.4 Trace 模型

Trace 是一个 Ghidra Program 的扩展，额外记录：

- 每个时间片（snap）的寄存器值
- 内存快照
- 线程和栈帧
- 断点列表
- 模块加载情况

这样可以在时间轴上回溯调试状态。

### 12.5 调试器 GUI

```
Ghidra/Debug/Debugger/src/main/java/ghidra/app/plugin/core/debug/gui/
├── listing/      # 调试列表（带箭头、断点）
├── memory/       # 内存视图
├── register/     # 寄存器视图
├── stack/        # 调用栈
├── breakpoint/   # 断点管理
├── control/      # 运行控制（运行/暂停/单步）
└── modules/      # 已加载模块
```

---

## 十三、文件加载器 Loader

Ghidra 通过 Loader 插件支持多种文件格式。

### 13.1 Loader 接口

源码位置：

```
Ghidra/Features/Base/src/main/java/ghidra/app/util/opinion/Loader.java
```

```java
public interface Loader {
    String getName();
    Collection<LoadSpec> getSupportedLoadSpecs(ByteProvider provider);
    void load(ByteProvider provider, LoadSpec loadSpec, 
              List<Option> options, Program program, TaskMonitor monitor,
              MessageLog log) throws IOException, CancelledException;
}
```

### 13.2 内置 Loader

| Loader | 格式 |
|--------|------|
| `PeLoader` | Windows PE |
| `ElfLoader` | Linux ELF |
| `MachoLoader` | macOS Mach-O |
| `DmgLoader` | Apple Disk Image |
| `NTRomLoader` | Nintendo DS ROM |
| `RawBinaryLoader` | 原始二进制 |

### 13.3 Loader 工作流程

1. `getSupportedLoadSpecs()` 判断能否加载文件
2. 用户选择 LoadSpec（语言、编译器规格）
3. `load()` 被调用
4. Loader 解析文件头，创建 `MemoryBlock`
5. 设置入口点、符号、重定位
6. 触发自动分析

### 13.4 代码示例：获取文件字节

```java
import ghidra.app.util.bin.BinaryReader;
import ghidra.app.util.bin.ByteProvider;

ByteProvider provider = currentProgram.getMemory().getLoadedAndInitializedAddressSet();
// 或在 Loader 中使用传入的 provider
BinaryReader reader = new BinaryReader(provider, true);
int magic = reader.readNextInt();
```

---

## 十四、完整实战脚本示例

### 14.1 示例 1：统计函数数量与大小

```java
import ghidra.app.script.GhidraScript;
import ghidra.program.model.listing.*;
import ghidra.program.model.address.*;

public class FunctionStatsScript extends GhidraScript {
    public void run() throws Exception {
        FunctionManager fm = currentProgram.getFunctionManager();
        int count = 0;
        long totalSize = 0;
        
        for (Function f : fm.getFunctions(true)) {
            AddressSetView body = f.getBody();
            long size = body.getNumAddresses();
            totalSize += size;
            count++;
        }
        
        println("函数总数: " + count);
        println("平均大小: " + (count == 0 ? 0 : totalSize / count));
    }
}
```

### 14.2 示例 2：查找所有字符串引用

```java
import ghidra.app.script.GhidraScript;
import ghidra.program.model.data.*;
import ghidra.program.model.listing.*;
import ghidra.program.model.symbol.*;

public class StringReferenceScript extends GhidraScript {
    public void run() throws Exception {
        DataIterator it = currentProgram.getListing().getData(true);
        while (it.hasNext()) {
            Data d = it.next();
            if (d.getDataType() instanceof StringDataType) {
                String s = (String) d.getValue();
                Reference[] refs = currentProgram.getReferenceManager().getReferencesTo(d.getAddress());
                if (refs.length > 0) {
                    println("字符串 '" + s + "' 被引用 " + refs.length + " 次");
                }
            }
        }
    }
}
```

### 14.3 示例 3：批量反编译函数

```java
import ghidra.app.script.GhidraScript;
import ghidra.app.decompiler.*;
import ghidra.program.model.listing.*;

public class BatchDecompileScript extends GhidraScript {
    public void run() throws Exception {
        DecompInterface ifc = new DecompInterface();
        ifc.openProgram(currentProgram);
        
        FunctionManager fm = currentProgram.getFunctionManager();
        for (Function f : fm.getFunctions(true)) {
            DecompileResults res = ifc.decompileFunction(f, 30 * 1000, monitor);
            if (res.decompileCompleted()) {
                println("\n=== " + f.getName() + " ===");
                println(res.getDecompiledFunction().getC());
            }
        }
        ifc.dispose();
    }
}
```

### 14.4 示例 4：自定义数据类型批量应用

```java
import ghidra.app.script.GhidraScript;
import ghidra.program.model.data.*;
import ghidra.program.model.listing.*;
import ghidra.program.model.address.*;

public class ApplyStructScript extends GhidraScript {
    public void run() throws Exception {
        DataTypeManager dtm = currentProgram.getDataTypeManager();
        DataType struct = dtm.getDataType(new DataTypePath("/", "MyStruct"));
        
        if (struct == null) {
            println("未找到 MyStruct");
            return;
        }
        
        Address start = currentAddress;
        for (int i = 0; i < 10; i++) {
            Address addr = start.add(i * struct.getLength());
            createData(addr, struct);
        }
    }
}
```

### 14.5 示例 5：PyGhidra 反编译

```python
import pyghidra

with pyghidra.open_program("/path/to/binary") as program:
    from ghidra.app.decompiler import DecompInterface
    from ghidra.program.model.listing import FunctionManager
    
    ifc = DecompInterface()
    ifc.openProgram(program)
    
    fm = program.getFunctionManager()
    func_iter = fm.getFunctions(True)
    
    for func in func_iter:
        if "main" in func.getName():
            res = ifc.decompileFunction(func, 30 * 1000, None)
            print(res.getDecompiledFunction().getC())
            break
```

---

## 十五、学习路线与调试技巧

### 15.1 推荐学习路线

```
第一阶段：程序模型
  └─ Program / Listing / Instruction / Function / Memory

第二阶段：地址与 P-code
  └─ Address / AddressSpace / Varnode / PcodeOp

第三阶段：扩展机制
  └─ Plugin / Analyzer / Script

第四阶段：处理器支持
  └─ Sleigh 语言 / SleighLanguage / SleighInstructionPrototype

第五阶段：反编译器
  └─ DecompInterface / Clang* / HighFunction / C++ 引擎

第六阶段：高级功能
  └─ Debugger / PyGhidra / VersionTracking / BSim
```

### 15.2 调试 Ghidra 源码的技巧

1. **使用 Eclipse**：Ghidra 官方推荐，有现成的 run configuration
2. **从脚本入手**：写简单脚本调用 API，打断点看内部流转
3. **阅读接口注释**：`Program.java`、`Address.java`、`Instruction.java` 的 Javadoc 非常详细
4. **追踪数据库操作**：关注 `ProgramDB` 和各 `*Manager` 类
5. **反编译器调试**：开启 `DecompileOptions` 的 debug 选项，看中间结果

### 15.3 常用断点位置

| 功能 | 建议断点类 |
|------|-----------|
| 插件加载 | `PluginManager.addPlugins()` |
| 反汇编 | `SleighInstructionPrototype` 构造函数 |
| 函数创建 | `FunctionManagerDB.createFunction()` |
| 符号创建 | `SymbolManager.createLabel()` |
| 反编译 | `DecompInterface.decompileFunction()` |
| 分析器 | `AutoAnalysisManager.scheduleAnalysis()` |
| 脚本执行 | `GhidraScript.run()` |

### 15.4 关键源码路径速查

| 主题 | 路径 |
|------|------|
| 插件基类 | `Ghidra/Framework/Project/src/main/java/ghidra/framework/plugintool/Plugin.java` |
| 工具窗口 | `Ghidra/Framework/Project/src/main/java/ghidra/framework/plugintool/PluginTool.java` |
| 插件管理器 | `Ghidra/Framework/Project/src/main/java/ghidra/framework/plugintool/PluginManager.java` |
| 程序接口 | `Ghidra/Framework/SoftwareModeling/src/main/java/ghidra/program/model/listing/Program.java` |
| 程序实现 | `Ghidra/Framework/SoftwareModeling/src/main/java/ghidra/program/database/ProgramDB.java` |
| 代码清单 | `Ghidra/Framework/SoftwareModeling/src/main/java/ghidra/program/database/ListingDB.java` |
| 指令管理 | `Ghidra/Framework/SoftwareModeling/src/main/java/ghidra/program/database/code/CodeManager.java` |
| 内存 | `Ghidra/Framework/SoftwareModeling/src/main/java/ghidra/program/database/mem/MemoryMapDB.java` |
| 符号表 | `Ghidra/Framework/SoftwareModeling/src/main/java/ghidra/program/database/symbol/SymbolManager.java` |
| 函数管理 | `Ghidra/Framework/SoftwareModeling/src/main/java/ghidra/program/database/function/FunctionManagerDB.java` |
| 地址 | `Ghidra/Framework/SoftwareModeling/src/main/java/ghidra/program/model/address/Address.java` |
| 地址空间 | `Ghidra/Framework/SoftwareModeling/src/main/java/ghidra/program/model/address/AddressSpace.java` |
| P-code | `Ghidra/Framework/SoftwareModeling/src/main/java/ghidra/program/model/pcode/PcodeOp.java` |
| Sleigh 实现 | `Ghidra/Framework/SoftwareModeling/src/main/java/ghidra/app/plugin/processors/sleigh/SleighLanguage.java` |
| 数据库 | `Ghidra/Framework/DB/src/main/java/db/` |
| Docking | `Ghidra/Framework/Docking/src/main/java/docking/` |
| 反编译接口 | `Ghidra/Features/Decompiler/src/main/java/ghidra/app/decompiler/DecompInterface.java` |
| 反编译 C++ | `Ghidra/Features/Decompiler/src/decompile/cpp/` |
| Analyzer | `Ghidra/Features/Base/src/main/java/ghidra/app/services/Analyzer.java` |
| 脚本基类 | `Ghidra/Features/Base/src/main/java/ghidra/app/script/GhidraScript.java` |
| Flat API | `Ghidra/Features/Base/src/main/java/ghidra/program/flatapi/FlatProgramAPI.java` |
| PyGhidra | `Ghidra/Features/PyGhidra/src/main/py/src/pyghidra/` |
| 调试器 | `Ghidra/Debug/Debugger/src/main/java/ghidra/app/plugin/core/debug/` |
| 加载器 | `Ghidra/Features/Base/src/main/java/ghidra/app/util/opinion/` |

---

## 结语

Ghidra 的源码虽然庞大，但其架构非常清晰：

- **数据层**：自研 DB 持久化 Program
- **模型层**：Program / Memory / Listing / SymbolTable / FunctionManager 等构建完整程序模型
- **语言层**：Sleigh 描述处理器，统一输出 P-code
- **分析层**：Analyzer 自动分析，Plugin/Script 扩展
- **表示层**：反编译器生成 C 代码，Docking GUI 展示

理解这套分层后，你就可以按需深入任何模块。建议从写脚本和读接口注释开始，逐步进入核心实现。
