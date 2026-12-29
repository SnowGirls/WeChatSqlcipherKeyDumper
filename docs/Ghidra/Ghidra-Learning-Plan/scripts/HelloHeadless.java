//Prints a greeting and the current program name.
//Referenced in: 10-第九周：Headless分析.md (Day 1)
//@category Headless

import ghidra.app.script.GhidraScript;

public class HelloHeadless extends GhidraScript {
    @Override
    public void run() throws Exception {
        println("Hello from Headless Ghidra!");
        println("Current program: " + currentProgram.getName());
        println("Entry point: " + currentProgram.getMinAddress());
    }
}
