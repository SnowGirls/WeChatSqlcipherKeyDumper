//Extract all strings from multiple binaries.
//Referenced in: 10-第九周：Headless分析.md (Day 3)
//@category Headless

import ghidra.app.script.GhidraScript;
import ghidra.program.model.data.StringDataType;
import ghidra.program.model.listing.Data;
import java.io.File;
import java.io.FileWriter;

public class BatchStrings extends GhidraScript {
    @Override
    public void run() throws Exception {
        if (getScriptArgs().length < 1) {
            println("Usage: BatchStrings <outputFile>");
            return;
        }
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
        println("Strings extracted for " + currentProgram.getName());
    }
}
