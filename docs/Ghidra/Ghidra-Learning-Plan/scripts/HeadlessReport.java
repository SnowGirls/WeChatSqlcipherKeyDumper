//Generate a simple analysis report and append it to a file.
//Referenced in: 10-第九周：Headless分析.md (Day 2)
//@category Headless

import ghidra.app.script.GhidraScript;
import ghidra.program.model.listing.Function;
import ghidra.program.model.listing.FunctionIterator;
import java.io.File;
import java.io.FileWriter;

public class HeadlessReport extends GhidraScript {
    @Override
    public void run() throws Exception {
        if (getScriptArgs().length < 1) {
            println("Usage: HeadlessReport <outputFile>");
            return;
        }
        String outPath = getScriptArgs()[0];
        FileWriter fw = new FileWriter(new File(outPath), true);
        fw.write("Program: " + currentProgram.getName() + "\n");
        fw.write("Entry: " + currentProgram.getMinAddress() + "\n");

        FunctionIterator funcs = currentProgram.getFunctionManager().getFunctions(true);
        int count = 0;
        while (funcs.hasNext() && !monitor.isCancelled()) {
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
