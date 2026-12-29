# 第九周：Headless 批量分析

> 目标：掌握 Ghidra Headless 模式，能在无 GUI 环境下批量分析二进制、运行脚本、生成报告。
> 预估时间：每天 1~1.5 小时，共 7 天。

---

## Day 1：认识 Headless 模式

### 任务 1.1：为什么要 Headless

- 批量分析大量样本
- CI/CD 集成
- 服务器环境无 GUI
- 自动化提取特征

### 任务 1.2：找到 analyzeHeadless

Ghidra 安装目录下：

```
<ghidra>/support/analyzeHeadless
```

例如：

```bash
/Users/XPENG/Workspaces/Ghidra/ghidra_12.2_PUBLIC/support/analyzeHeadless
```

### 任务 1.3：第一个 Headless 命令

```bash
/Users/XPENG/Workspaces/Ghidra/ghidra_12.2_PUBLIC/support/analyzeHeadless \
  /tmp/ghidra-headless-projects \
  MyProject \
  -import /Users/XPENG/Workspaces/Ghidra/ghidra/Ghidra-Learning-Plan/week1-targets/hello \
  -postScript /Users/XPENG/Workspaces/Ghidra/ghidra/Ghidra-Learning-Plan/scripts/HelloHeadless.java \
  -deleteProject
```

参数说明：
- `/tmp/ghidra-headless-projects`：Project 目录
- `MyProject`：Project 名
- `-import`：导入文件
- `-postScript`：分析后运行的脚本
- `-deleteProject`：分析完删除 Project

---

## Day 2：Headless 脚本与普通脚本的区别

### 任务 2.1：Headless 脚本特点

- 同样 extends `GhidraScript`
- 不能使用 GUI 相关 API
- 通常把结果输出到文件或 stdout

### 任务 2.2：创建输出到文件的脚本

`HeadlessReport.java`：

```java
//Generate a simple analysis report
//@category Headless

import ghidra.app.script.GhidraScript;
import ghidra.program.model.listing.Function;
import ghidra.program.model.listing.FunctionIterator;
import java.io.File;
import java.io.FileWriter;

public class HeadlessReport extends GhidraScript {
    @Override
    public void run() throws Exception {
        String outPath = getScriptArgs()[0];
        FileWriter fw = new FileWriter(new File(outPath), true);
        fw.write("Program: " + currentProgram.getName() + "\n");
        fw.write("Entry: " + currentProgram.getMinAddress() + "\n");

        FunctionIterator funcs = currentProgram.getFunctionManager().getFunctions(true);
        int count = 0;
        while (funcs.hasNext()) {
            Function f = funcs.next();
            fw.write("  " + f.getName() + " @ " + f.getEntryPoint() + "\n");
            count++;
            if (count >= 20) break;  // 限制输出数量
        }
        fw.write("---\n");
        fw.close();
        println("Report written to " + outPath);
    }
}
```

### 任务 2.3：运行并查看报告

```bash
/Users/XPENG/Workspaces/Ghidra/ghidra_12.2_PUBLIC/support/analyzeHeadless \
  /tmp/ghidra-headless-projects \
  MyProject \
  -import /Users/XPENG/Workspaces/Ghidra/ghidra/Ghidra-Learning-Plan/week1-targets/hello \
  -postScript /Users/XPENG/Workspaces/Ghidra/ghidra/Ghidra-Learning-Plan/scripts/HeadlessReport.java \
  -scriptPath /Users/XPENG/Workspaces/Ghidra/ghidra/Ghidra-Learning-Plan/scripts \
  -scriptlog /tmp/report.txt \
  -deleteProject
```

注意：`-scriptlog` 会把脚本输出写到文件。

---

## Day 3：批量导入目录

### 任务 3.1：准备多个样本

```bash
mkdir -p /Users/XPENG/Workspaces/Ghidra/ghidra/Ghidra-Learning-Plan/headless-samples
cp /Users/XPENG/Workspaces/Ghidra/ghidra/Ghidra-Learning-Plan/week1-targets/hello headless-samples/
cp /Users/XPENG/Workspaces/Ghidra/ghidra/Ghidra-Learning-Plan/week1-targets/calc headless-samples/
cp /Users/XPENG/Workspaces/Ghidra/ghidra/Ghidra-Learning-Plan/week1-targets/student headless-samples/
```

### 任务 3.2：批量分析脚本

`BatchStrings.java`：

```java
//Extract all strings from multiple binaries
//@category Headless

import ghidra.app.script.GhidraScript;
import ghidra.program.model.data.StringDataType;
import ghidra.program.model.listing.Data;
import java.io.File;
import java.io.FileWriter;

public class BatchStrings extends GhidraScript {
    @Override
    public void run() throws Exception {
        String outPath = getScriptArgs()[0];
        FileWriter fw = new FileWriter(new File(outPath), true);
        fw.write("=== " + currentProgram.getName() + " ===\n");
        for (Data d : currentProgram.getListing().getData(true)) {
            if (monitor.isCancelled()) break;
            if (d.getDataType() instanceof StringDataType) {
                String s = d.getValue();
                if (s != null && !s.trim().isEmpty()) {
                    fw.write(d.getAddress() + ": " + s + "\n");
                }
            }
        }
        fw.write("\n");
        fw.close();
    }
}
```

### 任务 3.3：批量运行

```bash
/Users/XPENG/Workspaces/Ghidra/ghidra_12.2_PUBLIC/support/analyzeHeadless \
  /tmp/ghidra-headless-projects \
  BatchProject \
  -import /Users/XPENG/Workspaces/Ghidra/ghidra/Ghidra-Learning-Plan/headless-samples \
  -postScript /Users/XPENG/Workspaces/Ghidra/ghidra/Ghidra-Learning-Plan/scripts/BatchStrings.java \
  -scriptPath /Users/XPENG/Workspaces/Ghidra/ghidra/Ghidra-Learning-Plan/scripts \
  -scriptlog /tmp/strings_report.txt \
  -deleteProject
```

查看 `/tmp/strings_report.txt`。

---

## Day 4：Headless 分析选项

### 任务 4.1：常用选项

| 选项 | 作用 |
|---|---|
| `-import <file/dir>` | 导入文件或目录 |
| `-process <project file>` | 处理 Project 中已有文件 |
| `-postScript <script>` | 自动分析后运行脚本 |
| `-preScript <script>` | 自动分析前运行脚本 |
| `-scriptPath <dir>` | 脚本搜索路径 |
| `-scriptlog <file>` | 脚本输出日志 |
| `-log <file>` | Ghidra 日志 |
| `-overwrite` | 覆盖已有 Project |
| `-readOnly` | 只读模式 |
| `-deleteProject` | 分析完删除 Project |
| `-noanalysis` | 不运行自动分析 |

### 任务 4.2：只导入不分析

```bash
analyzeHeadless /tmp/proj Test -import /path/to/bin -noanalysis
```

### 任务 4.3：处理已有 Project

```bash
analyzeHeadless /tmp/proj Test -process "hello" -postScript MyScript.java
```

---

## Day 5：提取函数特征

### 任务 5.1：写特征提取脚本

`FunctionFeatures.java`：

```java
//Extract function-level features for ML/matching
//@category Headless

import ghidra.app.script.GhidraScript;
import ghidra.program.model.listing.Function;
import ghidra.program.model.listing.FunctionIterator;
import java.io.File;
import java.io.FileWriter;

public class FunctionFeatures extends GhidraScript {
    @Override
    public void run() throws Exception {
        String outPath = getScriptArgs()[0];
        FileWriter fw = new FileWriter(new File(outPath), true);
        FunctionIterator funcs = currentProgram.getFunctionManager().getFunctions(true);
        while (funcs.hasNext() && !monitor.isCancelled()) {
            Function f = funcs.next();
            String name = f.getName();
            long entry = f.getEntryPoint().getOffset();
            int bodySize = f.getBody().getNumAddresses();
            int calls = f.getCallingFunctions(monitor).size();
            fw.write(String.format("%s,%s,0x%x,%d,%d\n",
                currentProgram.getName(), name, entry, bodySize, calls));
        }
        fw.close();
    }
}
```

### 任务 5.2：生成 CSV

```bash
analyzeHeadless /tmp/proj FeatProj \
  -import /Users/XPENG/Workspaces/Ghidra/ghidra/Ghidra-Learning-Plan/headless-samples \
  -postScript /Users/XPENG/Workspaces/Ghidra/ghidra/Ghidra-Learning-Plan/scripts/FunctionFeatures.java \
  -scriptPath /Users/XPENG/Workspaces/Ghidra/ghidra/Ghidra-Learning-Plan/scripts \
  -scriptlog /tmp/features.csv \
  -deleteProject
```

### 任务 5.3：用 Python 分析 CSV

```python
import pandas as pd
df = pd.read_csv('/tmp/features.csv', names=['program','name','entry','size','calls'])
print(df.sort_values('size', ascending=False).head(10))
```

---

## Day 6：与外部工具联动

### 任务 6.1：Headless + YARA

1. 用 Ghidra Headless 提取字符串。
2. 用 YARA 规则匹配字符串。

```bash
yara /path/to/rules.yar /tmp/extracted_strings.txt
```

### 任务 6.2：Headless + Python 后处理

写一个 Python 脚本读取 Ghidra 输出，做进一步分析：

```python
import json

with open('/tmp/functions.json') as f:
    data = json.load(f)

for prog in data:
    print(prog['program'], len(prog['functions']))
```

### 任务 6.3：JSON 输出脚本

把 `HeadlessReport.java` 改成输出 JSON：

```java
import com.google.gson.*;
// ... 用 Gson 构造 JSON 对象
```

（需要先导入 Gson jar，或手动拼接 JSON 字符串。）

---

## Day 7：综合练习与自查

### 任务 7.1：批量分析 10 个 crackme

1. 从 crackmes.one 下载 10 个 Linux/macOS crackme。
2. 写一个 Headless 脚本提取：
   - 程序名
   - 函数数量
   - 字符串中包含 `"password"`、`"flag"`、`"correct"` 的列表
   - main 函数地址
3. 批量运行并生成汇总报告。

### 任务 7.2：自查清单

- [ ] 能找到并使用 `analyzeHeadless`
- [ ] 能写可在 Headless 下运行的脚本
- [ ] 能理解 `-import`、`-postScript`、`-deleteProject` 等参数
- [ ] 能批量导入目录并处理
- [ ] 能把脚本输出写入文件
- [ ] 能提取函数级特征（地址、大小、调用数等）
- [ ] 能把 Headless 输出与 Python/YARA 等外部工具联动

---

> 第九周结束后，你应该能在无 GUI 环境下批量分析大量二进制，并把结果集成到自己的分析流程中。
