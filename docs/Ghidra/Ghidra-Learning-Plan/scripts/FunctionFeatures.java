//Extract function-level features (program, name, entry, size, call count).
//Referenced in: 10-第九周：Headless分析.md (Day 5)
//@category Headless

import ghidra.app.script.GhidraScript;
import ghidra.program.model.listing.Function;
import ghidra.program.model.listing.FunctionIterator;
import java.io.File;
import java.io.FileWriter;

public class FunctionFeatures extends GhidraScript {
    @Override
    public void run() throws Exception {
        if (getScriptArgs().length < 1) {
            println("Usage: FunctionFeatures <outputFile>");
            return;
        }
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
        println("Features extracted for " + currentProgram.getName());
    }
}
