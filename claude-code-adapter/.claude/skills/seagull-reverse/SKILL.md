---
name: seagull-reverse
description: Recover behavior, data structures, algorithms, and protocols from supplied PE, ELF, APK, firmware, dumps, disassembly, or captures.
---

# Reverse Engineering

Use this skill when the task contains a binary, mobile artifact, firmware image,
dump, crash, disassembly, obfuscated code, or undocumented protocol.

## Workflow

1. Hash and preserve the original artifact; write derived files separately.
2. Identify format, architecture, compiler/runtime clues, imports, strings,
   protections, entry points, and likely analysis toolchain.
3. Trace input, parsing, transformation, validation, persistence, and network
   paths. Record key functions, offsets, constants, and recovered structures.
4. Use static analysis first, then debugger, hook, emulator, or a minimal parser
   when dynamic evidence is needed.
5. Separate confirmed behavior from hypotheses and validate recovered logic
   against supplied samples with equivalent code or a reproducible harness.

## Output

Report the artifact hash, target profile, key functions and structures, commands
used, recovered code or parser, verification evidence, and remaining uncertainty.
