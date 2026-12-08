#!/usr/bin/env python3
"""Census guard: every decision on a variant or platform config key or value in builder/, overlay/ and
.github/workflows/ is a reviewed row of tests/data/variant-gates.txt, and a form the scan does not follow fails it.

SOURCES (generated, never listed by hand):
  - the keys: every key a config/<variant>.env sets (the env files that set VARIANT=) and every key a platform case
    arm sets (`pi) ARCH=arm64 ... PTABLE=mbr ;;` in platform_load);
  - the identity values: the variant names, the platform arm labels (pi, pc) and their ARCH / UNAME_M values.
TAINT (a fixpoint over all files): D (decision) = a key; a name assigned from a whole tainted word (`X=$K`,
`X="${K:-x}"`, an identity literal, `x="$(f "$K")"`), `for x in <tainted>`, a function's `$N` when a call passes a
whole tainted word at N, and every name a statement in scope binds (SCOPE below).
P (path) = a name holding a tainted word inside a longer word (`IMG="$OUT/$VARIANT.img"`). UPPER shell names are
global, lower shell names and Python names per file; `$name` matches a key in any case. Python by `ast` (names and
attributes matching a key, `os.environ["KEY"]`), workflows by `yaml.compose` (`${{ }}` contexts naming a key,
step and job outputs, env names).
SCOPE (a fixpoint over all files): a statement is in scope when it mentions (a key, an identity literal or a tainted
name as any token); when it sits in the branch of an in-scope condition (a G or S row, a pipeline with an in-scope
stage, a call of a function with a statement in scope or that calls one), in the body of an in-scope `for` / Python For,
With, If, While or Match, or after a return/break/continue in scope in the same function or loop; when it follows a
success end in scope (`exit 0`, a bare `exit`, an exit with a non-literal status, a call of a function that can end so,
Python sys.exit(0)) in the same function or file, or in a file that sources that file; when it is a call of a function
whose success end sits in its own in-scope branch, loop or rest (or that calls one); when it is a pipeline stage after
an in-scope stage; when it reads $? $_ PIPESTATUS or BASH_* right after an in-scope statement or a call of a function
with a statement in scope (or that calls one) of the same function (the state it reads is that statement's); or when it
is in the body of a function called from scope. A call runs the definitions of its name in the files joined to its file
by source lines (either way); every definition of the name when they hold none or the name is exported (`export -f`).
Every name a statement in scope binds or changes (an assignment of any form, read, mapfile, printf -v, getopts, a loop
variable, `${N:=..}`, an arithmetic assignment, a Python target, `as` name, match capture (`**rest` too), the `as`
name of an except whose try body has a statement in scope, a parameter whose default is tainted, or a receiver it
appends to) is tainted, whether or not the statement is a row; an env prefix on an external program and an
`env NAME=..` argument bind only the child's environment (a value given to it is an S row below). IN SCOPE the scan
follows only: a plain
assignment (literals, $name, ${name}, ${name op ..} for op :- - :+ + :? ?; `+=`; local/declare/typeset/readonly with no
option word but FORMS' (`declare -A NAME=()`); of an exported name: an S row); `for NAME in`; a call of an in-scan function ($N tainted when a tainted
word is at N, "$@"/"$*" when any $N is) whose stdin is not tainted; a message to the terminal; `: true false test [ [[
sleep kill trap`; a failure end (exit with a non-zero literal status, a function whose exits are all such): the run
fails and its condition's row covers it; Python Assign/AnnAssign of Names from a Name, constant, f-string of Names or a
literal-key environ read, For over such, If/While/Assert/Match tests, `pass`/`...`/a docstring, print/logging to the
terminal, sys.exit(<a str or non-zero int literal>) at module level outside a try body, a With with no `as`, a call
outside the file anywhere in a statement's head (every field but its statement lists: decorators, defaults,
annotations, returns, bases, keywords, an If/While/Assert test, a For target or iterable, a Match subject, a case
pattern or guard, a With item, an except type; an expression statement's own call and a literal-key environ read
excepted: an S row), a def or class whose head holds only Names and constants (no decorator), and a call of a
function in the file (its body is in scope, a tainted argument taints its parameters). Output goes to the terminal only
when the script's own output is not captured, piped or redirected by an in-tree line that runs it (by its path, its
installed name, or as the script given to python3, python, bash or sh), names it as the literal last path part of any
word or redirect word of a line whose output is taken (a forwarded word, stdin, a source operand, a pipeline stage
before a taken last stage; a line's output is also taken by a redirect, pipe or capture on its enclosing compound), or
names it in a literal string of a Python subprocess / os call; such an interpreter line whose script is not a literal
name, or that uses -c or -m, with its output captured, piped or redirected, is a STOP. The script's own diagnostic
log, `exec > >(tee -a FILE)` (with or without `2>&1`), is not followed (no line reads it back for a decision); any
other `exec` that redirects output to a file or a pipe is a STOP, and so is a line whose output is taken that runs
files it does not name (run-parts, find -exec / -execdir or xargs with the program `{}`). A word holding a binding
expansion (`${N:=..}`, `${N=..}`, an arithmetic assignment, ++, --) is a STOP in any statement, and a success end is a
STOP. A value that leaves to a program outside the scan (as a word or on stdin), a file, a child environment, or any
call or effect outside the scan in a branch that depends on one, is an S row. Every other statement in scope is a STOP
(an I row lists it). On every line, in scope or not: an install, copy, move or link of a scanned script under a name
without its stem is a STOP.
ROWS (one per statement, at its first line; I > G > L > X > S > P). R4: a row's text is its whole statement = its
physical lines, trimmed, a `\\`-newline removed (the next line joins raw, as the shell and Python read it), a Python
bracket line joined with one space; a newline inside a literal (a shell quote, `$'..'`, `${..}`, arithmetic, a heredoc
header to its terminator, a Python string token) is kept as `␤` with both lines exact (a row's or a stop's
statement holding `␤` is fatal):
  G condition: a test (`[`, `[[`, `test`, case subject, case pattern) or any condition command reading a D word, a P
    word in a string compare, or an identity literal; a predicate call (an in-scan function holding a gate) in a
    condition; Python tests, Compare, BoolOp, Match; a workflow `if:`.
  L literal set: a line naming two or more variants; a shell `for` or a Python binding over identity literals.
  X expansion: `${K:-x}` `${K-x}` `${K:+x}` `${K:=x}` `${K:?x}` on a tainted K, `(( ))` / `$(( ))` / `let` reading
    one, a key assigned from such a form.
  S sink: a value or effect leaving the scan (above); a workflow continue-on-error / timeout-minutes / runs-on /
    strategy holding a tainted expression or `matrix.*`.
  I reviewed exception: a statement a STOP of SCOPE or of the FAIL-CLOSED POSITIONS stops on, listed with its exact
    text (R4).
  P probe (`command -v`, /sys, /proc, /dev, uname, dpkg --print-architecture, `id`, cpuinfo): printed by --print as
    a review aid, never compared (machine probes are held by the pc first boot in pc-doc-run, not by this scan).
NOT ROWS: a comment; a statement out of scope; other text files: the two-variant line rule only.
FAIL-CLOSED POSITIONS (a form outside these lists is a STOP: exit 2 `STOP file:line: form`, unless an I row):
  (0) the command word = the first word after the leading `NAME=v` / `NAME+=v` and redirection words;
  (1) `$` forms: $NAME ${NAME} and the ops :- - :+ + := = :? ? % %% # ## / // ^^ ^ ,, , ${#NAME}
      ${NAME[@|*|digit|NAME]} $1.. $@ $* $# $? $$ $! $- $0, $(..) <(..) >(..) $((..)); `$'..'` and `\\$` are
      inert; a backtick stops;
  (2) a command word is a literal, "$@", or a script-relative path ($_here/ $_repo/ $R/ ${BASH_SOURCE[0]%/*}/ + a
      literal rest);
  (3) the NAME operands of declare typeset local export readonly unset read mapfile readarray let getopts printf -v
      wait -p and `-v` of test / [ / [[ are literal; declare/local/typeset -n stop; R1: `-v NAME`, `declare|typeset
      -p NAME` and `${a[NAME]}` read NAME (a condition on it is a G row, in `$( )` it taints);
  (4) eval stops; `ov`'s first argument is literal, a read of that key (R1; ov's $1 holds the name, not tainted);
      R1: any other key name as a literal token (`(?<![\\w$])[A-Z_][A-Z0-9_]*(?!\\w)` in the key set) in a word
      of any statement stops ("key name as a word"): arguments, assigned values and array elements, redirection
      targets, heredoc bodies, for lists, case subjects and patterns, a message's arguments too (a message that
      names a key is reviewed once as an I row); a code string or code heredoc is read in its language instead;
  (5) Python: eval exec compile globals locals vars __import__ importlib.import_module, get/set/del/hasattr with a
      non-str name, subprocess / os.system (popen exec* spawn*) with a computed command stop; so do an import-as or
      from-import of subprocess os builtins importlib, such a module, runner or builtin used as a value, getattr on
      one; a Python binding under a key gate is tainted;
  (6) workflow `${{ }}`: context paths (matrix inputs github env steps needs job runner), literals, == != && || !
      < > <= >= ( ) , and always success failure cancelled fromJSON contains startsWith endsWith format;
  (7) quoted text: a code position (trap, bash/sh -c (-lc ...), su/runuser -c, bash/sh -s + heredoc, python3 -c,
      python3 - + quoted heredoc) is scanned in its language (a non-literal code word stops); the program text of
      awk sed grep egrep fgrep, find -printf, printf's format, dpkg-query -f, date +FMT is not read; other quoted
      text with no `$` form is inert unless given to perl node ruby dash busybox flock script ssh; else a stop;
  (8) command words also after exec command builtin env nohup timeout runuser chroot sudo xargs find -exec setsid
      nice, and at the forwarded argument of a wrapper (a function running "$@" as a command, after its straight
      `shift N`; a shift in a branch or loop stops);
  (9) arithmetic bare names are reads; a bare name the scan ever assigns an identifier-like literal stops.
FORMS (after the closure, in scope only): a statement in scope holds only the word parts, subscripts, `[[` operators,
declaration options and arithmetic texts FORMS lists (the baseline above plus what today's tree uses in scope, each
with its handling); any other is a STOP `<form> in a variant-dependent statement is not a form this scan follows`.
Known limits: the scan reads names, not bash's own behaviour: no bash settings variables (POSIXLY_CORRECT,
BASH_COMPAT, GLOBIGNORE), no text re-read as code inside a value, no arithmetic re-evaluating a name's value. No
script uses one today; a script that needs one is a review question, not scan code.
  Fatal (exit 2, never an I row): a quote, heredoc or `$(` open at EOF, a Python or YAML file that does not parse, a
  quoted or folded `run:` scalar, PyYAML missing, a Python name CPython's symtable binds by a form no BIND clause names.

tests/data/variant-gates.txt: one row per line `KIND|holder|file|text` (R4; the holder = the check or
review that holds the branch). A new, changed or removed row turns this red until the list follows, after a review.
Equal rows name their own holders, or one holder starting with `each: `; a copied holder turns this red too.
The number of `OPEN:` holders (known gaps) must be OPEN_ROWS; a new gap turns this red.
--print writes `KIND|file:line|text` (P rows included); --self-test runs tests/data/variant-gates-mutants.txt.
EXIT: 0 = the tree matches the list, 1 = it does not, 2 = a stop or a parse failure.
"""
from __future__ import annotations

import ast
import io
import pathlib
import re
import shutil
import symtable
import sys
import tempfile
import tokenize
from collections import Counter

try:
    import yaml
except ImportError:
    print("FATAL: PyYAML missing (python3-yaml)", file=sys.stderr)
    sys.exit(2)

HERE = pathlib.Path(__file__).resolve().parents[1]
SCAN = ("builder", "overlay", ".github/workflows")
LIST = "tests/data/variant-gates.txt"
MUTANTS = "tests/data/variant-gates-mutants.txt"
OPEN_ROWS = 16  # rows whose holder starts with `OPEN:` (known gaps); a closed gap lowers it, a new gap fails
ARM_SETS = re.compile(r"^\s*([\w|-]+)\)\s+((?:[A-Z_][A-Z0-9_]*=\S+\s+)+);;")
IDENT = re.compile(r"[A-Za-z_]\w*\Z")
KEYTOK = re.compile(r"(?<![\w$])[A-Z_][A-Z0-9_]*(?!\w)")
ASSIGN_W = re.compile(r"([A-Za-z_]\w*)(\[[^]]*\])?(\+?)=")
ASSIGN_SUB = re.compile(r"([A-Za-z_]\w*)\[")
BRACE = re.compile(r"(#?)([A-Za-z_]\w*|\d+|[@*#?$!-])(\[(?:@|\*|\d+|[A-Za-z_]\w*)\])?(.*)\Z", re.DOTALL)
ROPS = sorted((":-", "-", ":+", "+", ":=", "=", ":?", "?", "%%", "%", "##", "#", "//", "/", "^^", "^", ",,", ","),
              key=len, reverse=True)
XOPS = {":-", "-", ":+", "+", ":=", "=", ":?", "?"}
# FORMS: the forms a statement IN SCOPE may hold (formcheck; any other is a STOP), with the handling that follows each
FORMS = {
    # ${name op ..}: the whole word takes the name's taint and the names in `..` are read (wtaint, vparts);
    # := = are the binding-expansion STOP (cell B*); census: ${#x} ${x#y} ${x//y/z} ${x:n}
    "op": XOPS | {"", "#len", "#", "//", ":sub"},
    "subscript": {"@"},  # census: ${a[@]} ${#a[@]}: the array's taint (vparts)
    "decl": {"-A"},  # census: declare -A NAME=(): binds NAME (bind, decl)
    "test": {"-eq", "-ne", "-lt", "-le", "-gt", "-ge"},  # `[[` two-letter operators; =~ binds BASH_REMATCH (bind)
}
# $(( )) (( )): integer literals, names, $name ${name} $N, + - * / % < > <= >= == != && || ! and parentheses
ARITH_FORM = re.compile(r"(?:\s+|\d+|\$?(?:[A-Za-z_]\w*|\d)|\$\{(?:[A-Za-z_]\w*|\d)\}|<=|>=|==|!=|&&|\|\||[-+*/%<>!()])*")
FORM_NAME = {"#len": "${#name}", ":sub": "${name:offset}"}
KEYWORDS = {"if", "then", "elif", "else", "fi", "while", "until", "do", "done", "for", "case", "esac", "{", "}", "!",
            "function", "time"}
MSG = {"say", "log", "echo", "warn", "die", "fail", "printf", "ok", "bad", "note", "info", "print", "cfg_reject"}
BUILTIN = {":", "true", "false", "set", "shift", "return", "exit", "cd", "pushd", "popd", "export", "local",
           "declare", "typeset", "readonly", "unset", "read", "mapfile", "readarray", "wait", "trap", "source", ".",
           "exec", "command", "builtin", "type", "hash", "ulimit", "umask", "test", "[", "[[", "let", "shopt",
           "getopts", "break", "continue", "eval", "kill", "sleep"}
FS = {"resize2fs", "mount", "umount", "curl", "wget", "cp", "mv", "rm", "mkdir", "rmdir", "ln", "chmod", "chown",
      "install", "tar", "xz", "sha256sum", "losetup", "e2fsck", "sgdisk", "parted", "truncate", "dd", "qemu-img",
      "gh", "stat", "du", "touch", "find", "ls", "rsync", "basename", "dirname", "realpath", "readlink", "head",
      "tail", "wc", "tee", "df", "sync", "fsck", "blkid", "findmnt", "partprobe", "unxz", "gzip", "zstd", "cat",
      "mktemp", "diff", "cmp", "file", "tune2fs", "dumpe2fs", "sfdisk", "fdisk", "fallocate", "jq", "sort", "uniq",
      "cut", "tr", "mountpoint"}
TOOLS = {"awk", "gawk", "mawk", "sed", "grep", "egrep", "fgrep"}
STOPPROG = {"perl", "node", "ruby", "dash", "busybox", "flock", "script", "ssh"}
SHELLS = {"bash", "sh"}
PYS = {"python3", "python"}
PY_BODIES = ("body", "orelse", "finalbody", "handlers", "cases")  # a Python statement's statement lists (py_head)
DOLLAR = re.compile(r"\$[A-Za-z_{(0-9@*#?$!-]")
NL = "␤"  # R4: a newline inside a literal, in a row's text
PROBE = re.compile(r"command -v|/sys/|/proc/|/dev/|\buname\b|dpkg --print-architecture|\bid -?[a-z]|cpuinfo")
GH_CTX = {"matrix", "inputs", "github", "env", "steps", "needs", "job", "runner"}
GH_FUNCS = {"always", "success", "failure", "cancelled", "fromJSON", "contains", "startsWith", "endsWith", "format"}
GH_TOK = re.compile(r"\s+|'(?:[^']|'')*'|-?\d+(?:\.\d+)?|==|!=|<=|>=|&&|\|\||[!()<>,]"
                    r"|[A-Za-z_][\w-]*(?:\.(?:[A-Za-z_][\w-]*|\*))*")
PY_STOP = {"eval", "exec", "compile", "globals", "locals", "vars", "__import__"}
# (5) the sink modules and their command runners: only `import subprocess` / `import os` and a direct call
# `subprocess.<f>(...)` / `os.system(...)` are followed; any other binding of them (import-as, from-import, a
# module, runner or PY_STOP builtin used as a value, getattr on a sink module) stops.
PY_MODS = {"subprocess", "os", "builtins", "__builtins__", "importlib"}
PY_RUN = {"subprocess": re.compile(r"(run|call|check_call|check_output|Popen|getoutput|getstatusoutput)\Z"),
          "os": re.compile(r"(system|popen|exec\w*|spawn\w*|posix_spawnp?)\Z"),
          "builtins": re.compile("(" + "|".join(sorted(PY_STOP)) + r")\Z")}
PY_RUN["__builtins__"] = PY_RUN["builtins"]
# the closed world (SCOPE, BIND, the channel table)
NOBIND = {":", "true", "false", "test", "[", "[[", "sleep", "kill", "trap"}
SPECIAL = {":", ".", "source", "break", "continue", "eval", "exec", "exit", "export", "readonly", "return", "set",
           "shift", "times", "trap", "unset", "local", "declare", "typeset"}  # an env prefix stays a bind before these
OPTARG = {"read": set("dinNptu"), "mapfile": set("dnOsuCc"), "readarray": set("dnOsuCc")}  # options taking a value
STATE = {"?", "_", "PIPESTATUS", "BASH_REMATCH", "BASH_ARGV", "BASH_ARGC", "BASH_COMMAND"}
ARITH_SET = re.compile(r"([A-Za-z_]\w*)\s*(?:\+\+|--|(?:<<|>>|[-+*/%&|^])?=(?!=))|(?:\+\+|--)\s*([A-Za-z_]\w*)")
PY_LAYOUT = {tokenize.NL, tokenize.COMMENT, tokenize.INDENT, tokenize.DEDENT, tokenize.ENDMARKER}


class Fatal(Exception):
    pass


# ---- shell lexer. A word is a list of parts: ("L", text) literal, ("E", char) escaped, ("Q", text, line)
# single-quoted, ("I", text) inert $'..', ("D", parts) double-quoted, ("V", name, op, line, rest parts, subscript),
# ("C", tokens, line, cmds) command / process substitution (cmds filled by the parser), ("A", text, line)
# arithmetic, ("ARR", words) array elements.
class Word:
    def __init__(self, parts, line):
        self.parts, self.line = parts, line

    def lit(self):
        """The literal text when the word has no expansion, else None."""
        out = []
        for p in flat(self.parts):
            if p[0] not in ("L", "E", "Q", "I"):
                return None
            out.append(p[1])
        return "".join(out)


def flat(parts):
    for p in parts:
        if p[0] == "D":
            yield from flat(p[1])
        else:
            yield p


def vparts(parts):
    """Every V part, also inside a V's rest word and array elements (not inside command substitutions)."""
    for p in flat(parts):
        if p[0] == "V":
            yield p
            if p[5] and IDENT.match(p[5]):  # R1: ${a[NAME]} reads NAME
                yield ("V", p[5], "", p[3], [], None)
            yield from vparts(p[4])
        elif p[0] == "ARR":
            for e in p[1]:
                yield from vparts(e.parts)


def subparts(parts):
    """Every C and A part, also inside V rests and array elements."""
    for p in flat(parts):
        if p[0] in ("C", "A"):
            yield p
        elif p[0] == "V":
            yield from subparts(p[4])
        elif p[0] == "ARR":
            for e in p[1]:
                yield from subparts(e.parts)


class Lexer:
    def __init__(self, ctx, text, line):
        self.ctx, self.s, self.i, self.line, self.pending = ctx, text, 0, line, []

    def peek(self, k=0):
        j = self.i + k
        return self.s[j] if j < len(self.s) else ""

    def fatal(self, line, what):
        raise Fatal(f"{self.ctx.rel}:{line}: {what}")

    def lit(self, text):
        """R4: text read from self.line on holds literal newlines: mark their lines, move self.line past them."""
        n = text.count("\n")
        self.ctx.lit.update(range(self.line, self.line + n))
        self.line += n

    def tokens(self, stop=False):
        """Tokens: ("W", word) ("OP", op, line) ("NL", line) ("R", op, target, heredoc) ("ARITH", text, line)."""
        toks, depth, cases, dbl = [], 0, 0, False
        while self.i < len(self.s):
            c = self.peek()
            if c == "\\" and self.peek(1) == "\n":
                self.ctx.joins.add(self.line)
                self.i, self.line = self.i + 2, self.line + 1
                continue
            if c in " \t":
                self.i += 1
                continue
            if c == "\n":
                toks.append(("NL", self.line))
                self.i, self.line = self.i + 1, self.line + 1
                self.heredocs()
                continue
            if c == "#":
                while self.i < len(self.s) and self.peek() != "\n":
                    self.i += 1
                continue
            if stop and c == ")" and depth == 0 and cases == 0:
                self.i += 1
                return toks
            if dbl and c == ";":
                toks.append(("OP", ";", self.line))
                self.i += 1
                continue
            if not dbl:
                if self.s.startswith("((", self.i) and cmd_start(toks):
                    line = self.line
                    toks.append(("ARITH", self.balanced(2, "((", "))"), line))
                    continue
                m = re.match(r"\d*(?:<<-|<<<|<<|<>|>>|>&|<&|&>>|&>|>\||<(?!\()|>(?!\())", self.s[self.i:])
                if m:
                    op = m.group(0).lstrip("0123456789")
                    self.i += m.end()
                    while self.peek() in (" ", "\t"):
                        self.i += 1
                    w = self.word()
                    hd = None
                    if op in ("<<", "<<-"):
                        hd = {"delim": w, "strip": op == "<<-", "line": None, "text": "", "parts": [],
                              "quoted": any(p[0] in ("Q", "D", "E") for p in w.parts)}
                        self.pending.append(hd)
                    toks.append(("R", op, w, hd))
                    continue
                op = next((o for o in ("&&", "||", ";;&", ";;", ";&", "|&", "|", "&", ";", "(", ")")
                           if self.s.startswith(o, self.i)), None)
                if op:
                    depth += (op == "(") - (op == ")")
                    toks.append(("OP", op, self.line))
                    self.i += len(op)
                    continue
            start = cmd_start(toks)
            w = self.word(dbl)
            lit = w.lit()
            if start and lit == "[[":
                dbl = True
            elif dbl and lit == "]]":
                dbl = False
            elif start and lit == "case":
                cases += 1
            elif lit == "esac" and cases:
                cases -= 1
            toks.append(("W", w))
        if stop:
            self.fatal(self.line, "`$(` not closed")
        if self.pending:
            self.fatal(self.line, "heredoc not terminated")
        return toks

    def balanced(self, skip, open_, close):
        """The text between an opener (skip chars) and its matching closer, counting parentheses."""
        self.i += skip
        start, depth = self.i, 1
        while self.i < len(self.s):
            if self.s.startswith(close, self.i) and depth == 1:
                text = self.s[start:self.i]
                self.i += len(close)
                self.lit(text)
                return text
            depth += (self.peek() == "(") - (self.peek() == ")")
            self.i += 1
        self.fatal(self.line, f"`{open_}` not closed")

    def heredocs(self):
        for hd in self.pending:
            delim = "".join(p[1] for p in flat(hd["delim"].parts) if p[0] in ("L", "E", "Q"))
            hd["line"], body = self.line, []
            while True:
                if self.i >= len(self.s):
                    self.fatal(hd["line"], f"heredoc `{delim}` not terminated")
                j = self.s.find("\n", self.i)
                j = len(self.s) if j < 0 else j
                ln = self.s[self.i:j]
                self.i, self.line = j + 1, self.line + 1
                if (ln.lstrip("\t") if hd["strip"] else ln) == delim:
                    break
                body.append(ln)
            hd["text"] = "\n".join(body)
            self.ctx.lit.update(range(hd["line"] - 1, self.line - 1))  # R4: header to terminator, one statement
            if not hd["quoted"]:
                hd["parts"] = Lexer(self.ctx, hd["text"], hd["line"]).dq(None)
        self.pending = []

    def word(self, dbl=False):
        parts, line = [], self.line
        meta = " \t\n;" if dbl else " \t\n;&|()<>"
        while self.i < len(self.s):
            c = self.peek()
            if c == "\\" and self.peek(1) == "\n":
                self.ctx.joins.add(self.line)
                self.i, self.line = self.i + 2, self.line + 1
                continue
            if c in meta:
                if c in "<>" and self.peek(1) == "(" and not dbl:
                    ln = self.line
                    self.i += 2
                    parts.append(("C", self.tokens(stop=True), ln, []))
                    continue
                if c == "(" and len(parts) == 1 and parts[0][0] == "L" and ASSIGN_W.fullmatch(parts[0][1]):
                    self.i += 1
                    parts.append(("ARR", [t[1] for t in self.tokens(stop=True) if t[0] == "W"]))
                    continue
                break
            if c == "'":
                ln, j = self.line, self.s.find("'", self.i + 1)
                if j < 0:
                    self.fatal(ln, "single quote open at EOF")
                text = self.s[self.i + 1:j]
                parts.append(("Q", text, ln))
                self.lit(text)
                self.i = j + 1
            elif c == '"':
                self.i += 1
                parts.append(("D", self.dq('"', self.line)))
            elif c == "\\":
                parts.append(("E", self.peek(1)))
                self.i += 2
            elif c == "$":
                parts.append(self.dollar())
            elif c == "`":
                self.backtick()
            else:
                j = self.i
                while j < len(self.s) and self.s[j] not in meta + "'\"\\$`":
                    j += 1
                parts.append(("L", self.s[self.i:j]))
                self.i = j
        return Word(parts, line)

    def backtick(self):
        self.ctx.stop(self.line, "backtick command substitution")
        j = self.s.find("`", self.i + 1)
        if j < 0:
            self.fatal(self.line, "backtick open at EOF")
        self.lit(self.s[self.i:j])
        self.i = j + 1

    def dq(self, end, line=None):
        """Double-quoted content (end '"') or a whole text read the same way (end None: heredoc body, ${} rest)."""
        parts = []
        while self.i < len(self.s):
            c = self.peek()
            if end and c == end:
                self.i += 1
                return parts
            if c == "\\" and self.peek(1) in '$`"\\\n':
                if self.peek(1) == "\n":
                    self.ctx.joins.add(self.line)
                    self.line += 1
                else:
                    parts.append(("E", self.peek(1)))
                self.i += 2
            elif c == "$" and self.peek(1) not in "\"'":  # `"..$"` and `"..$'"`: a literal $ inside double quotes
                parts.append(self.dollar())
            elif c == "`":
                self.backtick()
            else:
                self.lit(c)
                parts.append(("L", c))
                self.i += 1
        if end:
            self.fatal(line, "double quote open at EOF")
        return parts

    def dollar(self):
        line, nx = self.line, self.peek(1)
        if nx == "'":
            j = self.i + 2
            while j < len(self.s) and self.s[j] != "'":
                j += 2 if self.s[j] == "\\" else 1
            if j >= len(self.s):
                self.fatal(line, "$' quote open at EOF")
            text = self.s[self.i + 2:j]
            self.lit(text)
            self.i = j + 1
            return ("I", text)
        if nx == '"':
            self.i += 2
            return ("D", self.dq('"', line))
        if self.s.startswith("$((", self.i):
            return ("A", self.balanced(3, "$((", "))"), line)
        if nx == "(":
            self.i += 2
            return ("C", self.tokens(stop=True), line, [])
        if nx == "{":
            j, depth = self.i + 2, 1
            while j < len(self.s) and depth:
                if self.s[j] == "\\":
                    j += 1
                depth += (self.s[j] == "{") - (self.s[j] == "}")
                j += 1
            if depth:
                self.fatal(line, "`${` not closed")
            inner = self.s[self.i + 2:j - 1]
            self.lit(inner)
            self.i = j
            return self.brace(inner, line)
        m = re.match(r"[A-Za-z_]\w*|[0-9@*#?$!-]", self.s[self.i + 1:])
        if m:
            self.i += 1 + m.end()
            return ("V", m.group(0), "", line, [], None)
        self.i += 1
        return ("L", "$")

    def brace(self, inner, line):
        """(1): ${..} must be one allowlisted form, else a stop."""
        m = BRACE.match(inner)
        if m:
            pre, name, sub, rest = m.groups()
            if not pre and name != "!" and re.fullmatch(r":\d+(:\d+)?", rest):  # ${v:1} ${v:0:1}: a read of v
                return ("V", name, ":sub", line, [], sub[1:-1] if sub else None)
            op = next((o for o in ROPS if rest.startswith(o)), "")
            if (not rest or op) and not (pre and rest) and name != "!":
                rparts = Lexer(self.ctx, rest[len(op):], line).dq(None) if op else []
                return ("V", name, "#len" if pre else op, line, rparts, sub[1:-1] if sub else None)
        self.ctx.stop(line, f"expansion ${{{inner}}}")
        return ("L", "")


def cmd_start(toks):
    """True when the next word stands at a command-word position."""
    if not toks:
        return True
    t = toks[-1]
    return t[0] in ("NL", "OP") or (t[0] == "W" and t[1].lit() in
                                    ("then", "do", "else", "if", "elif", "while", "until", "!", "{", "time"))


# ---- parser: tokens -> a flat command list. kind cmd / for / case / pat / arith; ctrl = the enclosing
# if/while/until/case heads + the left of `&&` / `||`; cond = the command is a head or such a left side;
# pipefrom = the commands of the pipeline stage before (stdin), pipeout = stdout goes to the next stage; incap = inside
# `$(..)`; sub = in a subshell; frames / loops / forheads = the enclosing frames, loops and `for` heads; encl = the
# word-less cells that carry the redirects of an enclosing closed compound (`} > f`, `done > f`, `) > f`).
class Cmd:
    def __init__(self, kind, line, func, ctrl, loop):
        self.kind, self.line, self.func, self.ctrl, self.loop = kind, line, func, ctrl, loop
        self.words, self.assigns, self.redirs, self.cond, self.text, self.case = [], [], [], False, "", None
        self.cw, self.pname, self.var, self.step, self.fwdprog, self.atcmd, self.arith = 0, None, None, None, None, \
            False, []
        self.pipeout, self.pipefrom, self.incap, self.sub, self.forin = False, [], False, False, False
        self.frames, self.loops, self.forheads, self.encl = [], [], [], []


class Parser:
    def __init__(self, ctx, parent):
        self.ctx, self.out, self.stack, self.parent = ctx, [], [], parent  # frame: [kind, heads, phase, name]
        self.pipefrom, self.closed = [], []  # the stage feeding the next command; the last closed compound's commands
        self.justclosed = False  # the token before closed a compound: a redirect now belongs to it

    def func(self):
        f = next((f[3] for f in reversed(self.stack) if f[0] == "func"), None)
        return f or (self.parent.func if self.parent else None)

    def ctrl(self):
        out = list(self.parent.ctrl) if self.parent else []
        for f in self.stack:
            if f[0] in ("if", "while", "until", "case"):
                out += f[1]
        return out

    def loop(self):
        return any(f[0] in ("for", "while", "until") for f in self.stack) or bool(self.parent and self.parent.loop)

    def run(self, toks):
        i, andor, cur = 0, [], None
        while i <= len(toks):
            t = toks[i] if i < len(toks) else ("NL", 0)
            i += 1
            top = self.stack[-1] if self.stack else None
            justclosed, self.justclosed = self.justclosed, False
            if t[0] == "W":
                w, lit = t[1], t[1].lit()
                if top and top[0] == "case" and top[2] == "pat":
                    if lit == "esac" and cur is None:
                        self.pop()
                        continue
                    if cur is None:
                        cur = self.new("pat", w.line, andor)
                        cur.case, cur.cond = top[1][0], True
                    cur.words.append(w)
                    continue
                if cur is None and lit in KEYWORDS:
                    i = self.keyword(lit, w, toks, i, andor)
                    continue
                if cur is None and lit and IDENT.match(lit) and toks[i:i + 2] and \
                        [x[:2] for x in toks[i:i + 2]] == [("OP", "("), ("OP", ")")]:
                    self.stack.append(["fdef", [], "body", lit])  # NAME(): the next `{` opens its body
                    i += 2
                    continue
                if cur is None:
                    cur = self.new("cmd", w.line, andor)
                if not cur.words and lead_assign(w):
                    cur.assigns.append(split_assign(w))
                else:
                    cur.words.append(w)
            elif t[0] == "R":
                if cur is None:
                    cur = self.new("cmd", t[2].line, andor)
                    if justclosed:  # every closer (fi done } esac `)`) goes through pop()
                        for x in self.closed:
                            x.encl.append(cur)
                cur.redirs.append(t)
            elif t[0] == "ARITH":
                cur = self.new("arith", t[2], andor)
                cur.text = t[1]
            else:
                op = t[1] if t[0] == "OP" else "\n"
                if top and top[0] == "case" and top[2] == "pat" and op in ("(", "|", ")"):
                    if op == ")" and cur is not None:
                        top[1][1:] = [cur]  # this arm's pattern guards its body
                        top[2], cur = "body", None
                    continue
                if op in ("|", "|&"):  # a pipeline: this stage (a command or a closed compound) feeds the next
                    self.pipefrom = [cur] if cur is not None else self.closed
                    for x in self.pipefrom:
                        x.pipeout = True
                if op in ("&&", "||") and cur is not None:
                    cur.cond = True
                    andor.append(cur)
                elif op != "|":
                    andor = []
                cur = None
                if op in (";;", ";&", ";;&") and top and top[0] == "case":
                    top[2] = "pat"
                elif op == "(":
                    self.stack.append(["sub", [], "body", None])
                elif op == ")" and top and top[0] == "sub":
                    self.pop()
        for c in list(self.out):
            self.subs(c)
        return self.out

    def pop(self):
        fr = self.stack.pop()
        self.closed = [x for x in self.out if any(y is fr for y in x.frames)]
        self.justclosed = True

    def subs(self, c):
        words = c.words + [a[1] for a in c.assigns] + [r[2] for r in c.redirs] + \
            [Word(r[3]["parts"], r[3]["line"]) for r in c.redirs if r[3]]
        for w in words:
            for p in subparts(w.parts):
                if p[0] == "C" and not p[3]:
                    p[3].extend(self.ctx.parse(p[1], c) or [None])
                    p[3][:] = [x for x in p[3] if x is not None]

    def new(self, kind, line, andor):
        c = Cmd(kind, line, self.func(), self.ctrl() + list(andor), self.loop())
        c.pipefrom, self.pipefrom = self.pipefrom, []
        c.incap = self.parent is not None
        c.sub = c.incap or any(f[0] == "sub" for f in self.stack)
        c.frames = list(self.stack)  # the frame objects (compared by identity: `is`)
        c.loops = [f for f in self.stack if f[0] in ("for", "while", "until")]
        c.forheads = [f[1][0] for f in self.stack if f[0] == "for"] + (self.parent.forheads if self.parent else [])
        top = self.stack[-1] if self.stack else None
        if top and top[2] == "head":
            c.cond = True
            top[1].append(c)
        self.out.append(c)
        return c

    def keyword(self, lit, w, toks, i, andor):
        top = self.stack[-1] if self.stack else None
        if lit in ("if", "while", "until"):
            self.stack.append([lit, [], "head", None])
        elif lit == "elif" and top:
            top[2] = "head"
        elif lit in ("then", "do", "else") and top:
            top[2] = "body"
        elif lit in ("fi", "done", "}", "esac") and top:
            self.pop()
        elif lit == "{":
            if top and top[0] == "fdef":
                top[0] = "func"
            else:
                self.stack.append(["group", [], "body", None])
        elif lit == "function":
            name = toks[i][1].lit() if i < len(toks) and toks[i][0] == "W" else None
            i += 1
            while i < len(toks) and toks[i][0] == "OP" and toks[i][1] in ("(", ")"):
                i += 1
            self.stack.append(["fdef", [], "body", name])
        elif lit == "for":
            c = self.new("for", w.line, andor)
            if i < len(toks) and toks[i][0] == "ARITH":
                c.kind, c.text = "arith", toks[i][1]
                i += 1
            elif i < len(toks) and toks[i][0] == "W":
                c.var = toks[i][1].lit()
                i += 1
                if i < len(toks) and toks[i][0] == "W" and toks[i][1].lit() == "in":
                    i += 1
                    c.forin = True
                    while i < len(toks) and toks[i][0] == "W":
                        c.words.append(toks[i][1])
                        i += 1
            self.stack.append(["for", [c], "for", None])
        elif lit == "case":
            c = self.new("case", w.line, andor)
            c.cond = True
            if i < len(toks) and toks[i][0] == "W":
                c.words.append(toks[i][1])
                i += 1
            while i < len(toks) and toks[i][0] == "NL":
                i += 1
            if i < len(toks) and toks[i][0] == "W" and toks[i][1].lit() == "in":
                i += 1
            self.stack.append(["case", [c], "pat", None])
        return i


def assign_cut(w):
    """(name, i, k, reads) when w starts NAME= / NAME+= / NAME[sub]= / NAME[sub]+=: the value starts at offset k of
    part i; reads = the subscript's expansion parts (kept in the value word, so they count as reads), else None."""
    if not w.parts or w.parts[0][0] != "L":
        return None
    head = w.parts[0][1]
    m = ASSIGN_W.match(head)
    if m:
        return m.group(1), 0, m.end(), []
    m = ASSIGN_SUB.match(head)  # NAME[ with an expansion in the subscript: `CFG["$k"]="$v"`
    if not m or "]" in head[m.end():]:
        return None
    for i, p in enumerate(w.parts[1:], 1):
        if p[0] == "L" and "]" in p[1]:
            k = p[1].index("]")
            e = re.match(r"\]\+?=", p[1][k:])
            reads = [x for x in w.parts[1:i] if Word([x], w.line).lit() is None]
            return (m.group(1), i, k + e.end(), reads) if e else None
    return None


def split_assign(w):
    name, i, k, reads = assign_cut(w)
    rest = w.parts[i][1][k:]
    return (name, Word(reads + ([("L", rest)] if rest else []) + w.parts[i + 1:], w.line))


def lead_assign(w):
    return assign_cut(w) is not None


def as_read(w):
    """R1: a literal NAME operand that reads NAME taints like $NAME (not a function's $N: it holds the name)."""
    w.reads = w.lit()


# ---- one scanned file
class File:
    def __init__(self, root, path):
        self.rel = path.relative_to(root).as_posix()
        self.text = path.read_text(errors="replace")
        self.lines = self.text.splitlines()
        self.cmds, self.py, self.stops, self.local_d, self.local_p = [], [], [], set(), set()
        self.yml_if, self.yml_ctl, self.exprs, self.outputs = [], [], {}, []
        self.joins = set()  # R4: lines whose statement goes on on the next line
        self.lit = set()  # R4: lines whose newline is inside a literal (kept exact as NL in the row text)
        first = self.text.split("\n", 1)[0]
        if path.suffix == ".sh" or re.match(r"#!.*\b(ba)?sh\b", first):
            self.kind = "sh"
        elif path.suffix == ".py" or re.match(r"#!.*python", first):
            self.kind = "py"
        elif path.suffix in (".yml", ".yaml") and path.parent.name == "workflows":
            self.kind = "yml"
        else:
            self.kind = "text"

    def stop(self, line, form):
        self.stops.append((line, form))

    def span(self, n):
        """R4: the first and last line of the statement holding line n."""
        s = e = n
        while s - 1 in self.joins or s - 1 in self.lit:
            s -= 1
        while (e in self.joins or e in self.lit) and e < len(self.lines):
            e += 1
        return s, e

    def stmt(self, n):
        """R4: the text of the statement holding line n."""
        if not 0 < n <= len(self.lines):
            return ""
        s, e = self.span(n)
        if any(NL in ln for ln in self.lines[s - 1:e]):
            raise Fatal(f"{self.rel}:{s}: a statement holds the row newline mark {NL}")
        out = self.lines[s - 1]
        for k in range(s, e):  # line k ends, line k + 1 (self.lines[k]) joins
            ln = self.lines[k]
            if k in self.lit:  # a newline inside a literal: both lines exact
                out += NL + ln
            elif self.lines[k - 1].endswith("\\"):  # `\`-newline: only those two characters go, the next joins raw
                out = out[:-1] + ln
            else:  # a Python bracket line: one space
                out = out.rstrip() + " " + ln.lstrip()
        return out.strip()

    def parse(self, toks, parent):
        cmds = Parser(self, parent).run(toks)
        self.cmds += cmds
        return cmds

    def shell(self, text, line, parent=None):
        return self.parse(Lexer(self, text, line).tokens(), parent)


# ---- the scan
class Scan:
    def __init__(self, root):
        self.root = pathlib.Path(root)
        self.envs = variant_envs(self.root)
        self.files = [File(self.root, p) for p in files(self.root)]
        self.keys = {k for kv in self.envs.values() for k in kv}
        self.ident = set(self.envs)
        for f in self.files:
            for ln in f.lines if f.kind == "sh" else ():
                m = ARM_SETS.match(ln)
                if m:
                    self.ident.update(m.group(1).split("|"))
                    for a in m.group(2).split():
                        k, v = a.split("=", 1)
                        self.keys.add(k)
                        if k in ("ARCH", "UNAME_M"):
                            self.ident.add(v)
        self.ukeys = {k.upper() for k in self.keys}
        self.gd, self.gp, self.fd, self.ghout = set(), set(), set(), set()  # global D / P, "func:N", outputs
        self.funcs, self.wrap, self.fwd, self.pred, self.identlit = {}, {}, set(), set(), set()
        self.cur_func = None
        for f in self.files:
            if f.kind == "sh":
                f.shell(f.text, 1)
            elif f.kind == "yml":
                self.yml(f)
            elif f.kind == "py":
                self.pycode(f, f.text, 1, fatal=True)
        self.code_positions()
        self.structure()
        self.taint()
        self.closure()

    # names and words
    def tname(self, f, name):
        if name.isdigit() and name != "0":
            return "D" if f"{self.cur_func}:{name}" in self.fd else None
        if name in ("@", "*"):  # "$@" / "$*" are tainted when any $N is
            return "D" if any(k.startswith(f"{self.cur_func}:") for k in self.fd) else None
        if name.startswith("__E"):
            return "D" if self.expr_taint(f.exprs.get(name, "")) else None
        if name.upper() in self.ukeys:
            return "D"
        if name == name.upper():
            return "D" if name in self.gd else ("P" if name in self.gp else None)
        return "D" if name in f.local_d else ("P" if name in f.local_p else None)

    def wtaint(self, f, w, func):
        """D = a whole tainted word, P = a tainted name inside a longer word, None = untainted."""
        self.cur_func = func
        if getattr(w, "reads", None):
            return "D" if self.tname(f, w.reads) == "D" else None
        sig = [p for p in flat(w.parts) if not (p[0] == "L" and p[1] == "")]
        if len(sig) == 1 and sig[0][0] == "V":
            v = sig[0]
            if self.tname(f, v[1]) == "D" or (v[5] and IDENT.match(v[5]) and self.tname(f, v[5]) == "D"):
                return "D"
            if v[2] in (":-", "-", ":=", "=") and self.wtaint(f, Word(v[4], 0), func) == "D":
                return "D"
        if len(sig) == 1 and sig[0][0] == "C" and any(self.wtaint(f, a, func) == "D"
                                                      for c in sig[0][3] for a in c.words[1:]):
            return "D"
        if w.lit() in self.ident:
            return "D"
        if any(p[0] == "A" and self.arith_reads(f, p[1], func) for p in subparts(w.parts)):  # a tainted $(( ))
            return "D" if len(sig) == 1 and sig[0][0] == "A" else "P"
        for v in vparts(w.parts):
            self.cur_func = func
            if self.tname(f, v[1]):
                return "P"
        for p in subparts(w.parts):
            if p[0] == "C" and any(self.wtaint(f, a, func) for c in p[3] for a in c.words[1:]):
                return "P"
        return None

    # workflows
    def yml(self, f):
        try:
            root = yaml.compose(f.text)
        except yaml.YAMLError as e:
            raise Fatal(f"{f.rel}: YAML does not parse: {e}")
        self.ywalk(f, root, None, None, None)

    def ywalk(self, f, node, key, job, step):
        if isinstance(node, yaml.ScalarNode):
            for m in re.finditer(r"\$\{\{(.*?)\}\}", node.value, re.DOTALL):
                ln = node.start_mark.line + 1 + node.value[:m.start()].count("\n") + (node.style == "|")
                self.gh_check(f, ln, m.group(1))
            return
        if isinstance(node, yaml.SequenceNode):
            for n in node.value:
                self.ywalk(f, n, key, job, step)
            return
        if not isinstance(node, yaml.MappingNode):
            return
        items = {k.value: v for k, v in node.value if isinstance(k, yaml.ScalarNode)}
        if "steps" in items or "runs-on" in items:
            job = key
        if "run" in items or "uses" in items:
            step = items["id"].value if isinstance(items.get("id"), yaml.ScalarNode) else None
        for k, v in node.value:
            name, line = k.value, k.start_mark.line + 1
            if name == "if" and isinstance(v, yaml.ScalarNode):
                expr = re.sub(r"^\s*\$\{\{(.*)\}\}\s*$", r"\1", v.value, flags=re.DOTALL)
                if "${{" not in v.value:
                    self.gh_check(f, line, expr)
                f.yml_if.append((line, expr))
            elif name in ("continue-on-error", "timeout-minutes", "runs-on", "strategy"):
                f.yml_ctl += [(s.start_mark.line + 1, s.value) for s in scalars(v)]
            elif name == "run" and isinstance(v, yaml.ScalarNode):
                if v.style not in ("|", None):
                    raise Fatal(f"{f.rel}:{line}: a quoted or folded run: scalar cannot be mapped by line")
                line0 = v.start_mark.line + (2 if v.style == "|" else 1)
                for m in re.finditer(r"\$\{\{(.*?)\}\}", v.value, re.DOTALL):
                    self.gh_check(f, line0 + v.value[:m.start()].count("\n"), m.group(1))

                def placeholder(m):
                    k_ = f"__E{len(f.exprs)}"
                    f.exprs[k_] = m.group(1)
                    return "${" + k_ + "}"
                for c in f.shell(re.sub(r"\$\{\{(.*?)\}\}", placeholder, v.value, flags=re.DOTALL), line0):
                    c.step = step
                continue
            elif name == "env" and isinstance(v, yaml.MappingNode):
                f.outputs += [("env", a.value, b.value) for a, b in v.value if isinstance(b, yaml.ScalarNode)]
            elif name == "outputs" and isinstance(v, yaml.MappingNode) and job:
                f.outputs += [(f"needs.{job}.outputs", a.value, b.value) for a, b in v.value
                              if isinstance(b, yaml.ScalarNode)]
            self.ywalk(f, v, name, job, step)

    def gh_check(self, f, line, expr):
        """(6): a workflow expression is built from the allowlist only."""
        toks = [t for t in GH_TOK.findall(expr) if t.strip()]
        if re.sub(r"\s+", "", "".join(toks)) != re.sub(r"\s+", "", expr):
            f.stop(line, f"workflow expression ${{{{{expr.strip()}}}}}")
            return
        for j, t in enumerate(toks):
            if re.match(r"[A-Za-z_]", t):
                if j + 1 < len(toks) and toks[j + 1] == "(":
                    if t not in GH_FUNCS:
                        f.stop(line, f"workflow function {t}()")
                elif t.split(".")[0] not in GH_CTX and t not in ("true", "false", "null"):
                    f.stop(line, f"workflow context {t}")

    def expr_taint(self, expr):
        for t in GH_TOK.findall(expr):
            if t.startswith("'"):
                if t.strip("'") in self.ident:
                    return True
                continue
            segs = t.split(".")
            if (segs[0] in ("matrix", "inputs", "env") or t.startswith("github.event.inputs.")) and len(segs) > 1 \
                    and (segs[-1].upper() in self.ukeys or segs[-1] in self.gd):
                return True
            if segs[0] in ("steps", "needs") and t in self.ghout:
                return True
        return False

    # (7) code positions, (8) command words, (2) (3) (4)
    def resolve(self, c, words):
        """(8)(a): skip the exec-like prefixes; the index of the command word in words."""
        j = 0
        opt = lambda k: k < len(words) and (words[k].lit() or "").startswith("-")
        while j < len(words):
            w = words[j].lit()
            if w in ("exec", "builtin", "nohup", "setsid", "sudo") or \
                    (w == "command" and not (j + 1 < len(words) and words[j + 1].lit() in ("-v", "-V"))):
                j += 1
                while opt(j):
                    j += 1 + (words[j].lit() in ("-u", "-g"))
            elif w == "env":
                j += 1
                while j < len(words):
                    x = words[j].lit()
                    if x in ("-i", "-"):
                        j += 1
                    elif x == "-u":
                        j += 2
                    elif lead_assign(words[j]):
                        c.assigns.append(split_assign(words[j]))
                        j += 1
                    else:
                        break
            elif w in ("timeout", "chroot"):
                j += 1
                while opt(j):
                    j += 1 + (words[j].lit() in ("-s", "-k"))
                j += 1  # DURATION / ROOT
            elif w == "nice":
                j += 1 + 2 * (j + 1 < len(words) and words[j + 1].lit() == "-n")
            elif w == "runuser" and not any(x.lit() == "-c" for x in words[j:]):
                k = next((k for k in range(j, len(words)) if words[k].lit() == "--"), None)
                j = k + 1 if k is not None else len(words)
            elif w == "xargs":
                j += 1
                while opt(j):
                    j += 1 + (words[j].lit() in ("-n", "-I", "-P", "-d", "-L", "-s", "-a", "-E"))
            else:
                return j
        return j

    def code_positions(self):
        todo = True
        while todo:
            todo = False
            for f in self.files:
                for c in f.cmds:
                    if not getattr(c, "headed", False):
                        c.headed = True
                        self.head(f, c)
            self.wrappers()
            for f in self.files:
                for c in list(f.cmds):
                    if not getattr(c, "seen", False):
                        c.seen = todo = True
                        self.command(f, c)

    def head(self, f, c):
        """The command word after the exec-like prefixes (c.cw, c.pname)."""
        for _, val in c.assigns:
            for p in flat(val.parts):
                if p[0] == "Q" and DOLLAR.search(p[1]):
                    f.stop(p[2], "quoted text with a $ form assigned")
        if c.kind != "cmd" or not c.words:
            return
        j = c.cw = self.resolve(c, c.words)
        if j < len(c.words):
            self.cmdword(f, c, c.words[j])
            c.pname = (c.words[j].lit() or "").rsplit("/", 1)[-1] or None

    def command(self, f, c):
        """The arguments; a wrapper call (8)(b) is read as the command it forwards."""
        if c.kind != "cmd" or c.cw >= len(c.words):
            self.key_words(f, c, [] if c.kind == "cmd" else c.words, None)  # for / case / pattern words
            return
        name, args = c.pname, c.words[c.cw + 1:]
        if name in self.wrap:
            pos = c.cw + self.wrap[name]
            if pos >= len(c.words):
                return
            self.cmdword(f, c, c.words[pos])
            rest = c.words[pos:]
            j = self.resolve(c, rest)
            if j >= len(rest):
                return
            if j:
                self.cmdword(f, c, rest[j])
            name, args = (rest[j].lit() or "").rsplit("/", 1)[-1] or None, rest[j + 1:]
            c.fwdprog = (name or "<computed>", args)  # a computed forwarded word (an I row) runs a program outside
        if name == "eval":
            f.stop(c.line, "eval")
        if name == "ov" and (not args or args[0].lit() is None):
            f.stop(c.line, "ov with a computed name")
        self.names(f, c, name, args)
        if name == "find":
            for k, a in enumerate(args[:-1]):
                if a.lit() in ("-exec", "-execdir"):
                    self.cmdword(f, c, args[k + 1])
        code, skip = None, set()
        if name == "trap" and args:
            code = ("sh", 0)
        elif name in SHELLS:
            for k, a in enumerate(args):
                x = a.lit() or ""
                if x.startswith("-") and not x.startswith("--") and "c" in x[1:]:
                    code = ("sh", k + 1) if k + 1 < len(args) else None
                    break
                if x.startswith("-") and not x.startswith("--") and "s" in x[1:]:
                    code = ("sh-hd", None)
                    break
            if not args:
                code = ("sh-hd", None)
        elif name in ("su", "runuser"):
            code = next((("sh", k + 1) for k, a in enumerate(args[:-1]) if a.lit() == "-c"), None)
        elif name in PYS:
            for k, a in enumerate(args):
                if a.lit() == "-c" and k + 1 < len(args):
                    code = ("py", k + 1)
                    break
                if a.lit() == "-":
                    code = ("py-hd", None)
                    break
        if name in TOOLS:
            skip = set(range(len(args)))
        elif name == "printf":
            skip = {2} if args and args[0].lit() == "-v" else {0}
        for k, a in enumerate(args):
            prev = args[k - 1].lit() if k else None
            if (name == "find" and prev == "-printf") or (name == "dpkg-query" and (prev in ("-f", "--showformat") or
                                              re.match(r"(-f|--showformat)=", (a.parts[0][1] if a.parts and a.parts[0][0] == "L" else "")))) \
                    or (name == "date" and (a.lit() or "").startswith("+")):
                skip.add(k)
        hds = [r[3] for r in c.redirs if r[3]]
        if code and code[0] in ("sh", "py"):
            w = args[code[1]]
            skip.add(code[1])
            if w.lit() is None:
                f.stop(c.line, f"{name}: code word not literal")
            else:
                q = [p for p in flat(w.parts) if p[0] == "Q"]
                line = q[0][2] if q else w.line
                if code[0] == "sh":
                    f.shell(w.lit(), line, c)
                else:
                    self.pycode(f, w.lit(), line)
        elif code and hds:
            for h in hds:
                if not h["quoted"]:
                    f.stop(c.line, f"unquoted heredoc to {name}")
                elif code[0] == "sh-hd":
                    f.shell(h["text"], h["line"], c)
                else:
                    self.pycode(f, h["text"], h["line"])
            hds = []
        for k, a in enumerate(args):
            if k not in skip:
                for p in flat(a.parts):
                    if p[0] == "Q" and (DOLLAR.search(p[1]) or name in STOPPROG):
                        f.stop(p[2], f"quoted text given to {name}")
        for h in hds:
            if h["quoted"] and (DOLLAR.search(h["text"]) or name in STOPPROG):
                f.stop(c.line, f"quoted heredoc with a $ form given to {name}")
        if name in STOPPROG and any(a.lit() in ("-e", "-c") for a in args):
            f.stop(c.line, f"code given to {name}")
        self.key_words(f, c, args, code)

    def key_words(self, f, c, args, code):
        """R1: any other key name as a literal token in a word of the statement stops."""
        hd_code = code and code[0] in ("sh-hd", "py-hd")  # its heredoc is read in its language
        todo = list(enumerate(args)) + [(None, v) for _, v in c.assigns] + \
            [(None, r[2]) for r in c.redirs] + \
            [(None, Word(r[3]["parts"] or [("L", r[3]["text"])], r[3]["line"])) for r in c.redirs  # quoted: its text
             if r[3] and not hd_code]
        while todo:
            k, a = todo.pop()
            todo += [(None, e) for p in flat(a.parts) if p[0] == "ARR" for e in p[1]]
            scanned = code and code[0] in ("sh", "py") and code[1] == k  # read in its language
            if scanned or getattr(a, "operand", False) or getattr(a, "reads", None):
                continue
            txt = "".join(p[1] if p[0] in ("L", "Q", "E", "I") else " " for p in flat(a.parts))
            if any(t in self.keys for t in KEYTOK.findall(txt)):
                f.stop(c.line, "key name as a word")

    def cmdword(self, f, c, w):
        """(2): a literal, "$@", or a script-relative path with a literal rest."""
        if w.lit() is not None:
            return
        sig = [p for p in flat(w.parts) if not (p[0] == "L" and p[1] == "")]
        if len(sig) == 1 and sig[0][0] == "V" and sig[0][1] == "@" and not sig[0][2]:
            c.atcmd = True
            return
        base = sig[0] if sig and sig[0][0] == "V" else None
        if base and ((base[1] in ("_here", "_repo", "R") and not base[2]) or
                     (base[1] == "BASH_SOURCE" and base[2] == "%" and base[5] == "0")) \
                and len(sig) > 1 and all(p[0] in ("L", "E", "Q") for p in sig[1:]) and sig[1][1].startswith("/"):
            return
        f.stop(w.line, "command word not literal")

    def names(self, f, c, name, args):
        """(3): the NAME operands of the name-taking builtins are literal."""
        def need(w, what, read=False):
            w.operand = True
            if lead_assign(w):
                c.assigns.append(split_assign(w))
            elif w.lit() is None or not IDENT.match(w.lit()):
                f.stop(c.line, f"{what}: computed name")
            elif read:
                as_read(w)
        if name in ("declare", "typeset", "local", "export", "readonly"):
            shows = False
            for a in args:
                x = a.lit()
                if x and x[0] in "-+":
                    if "n" in x[1:] and name != "export":
                        f.stop(c.line, f"{name} {x}")
                    shows |= name in ("declare", "typeset") and x[0] == "-" and "p" in x[1:]
                    continue
                need(a, name, shows)
        elif name == "unset":
            for a in args:
                if not (a.lit() or "").startswith("-"):
                    need(a, name)
        elif name in ("read", "mapfile", "readarray"):
            takes = {"-d", "-p", "-t", "-u", "-n", "-N", "-i"} if name == "read" else \
                {"-d", "-n", "-O", "-s", "-u", "-C", "-c"}
            k = 0
            while k < len(args):
                x = args[k].lit()
                if x == "-a" and name == "read" and k + 1 < len(args):
                    need(args[k + 1], name)
                    k += 2
                elif x in takes:
                    k += 2
                elif x and x.startswith("-"):
                    k += 1
                else:
                    need(args[k], name)
                    k += 1
        elif name == "let":
            for a in args:
                if a.lit() is None:
                    f.stop(c.line, "let: computed expression")
                else:
                    c.arith.append(a.lit())
        elif name == "getopts" and len(args) > 1:
            need(args[1], name)
        elif name == "printf" and len(args) > 1 and args[0].lit() == "-v":
            need(args[1], "printf -v")
        elif name == "wait":
            for k, a in enumerate(args[:-1]):
                if a.lit() == "-p":
                    need(args[k + 1], "wait -p")
        if name in ("test", "[", "[["):
            for k, a in enumerate(args[:-1]):
                if a.lit() == "-v":
                    need(args[k + 1], f"{name} -v", True)
        if name == "ov" and args and IDENT.match(args[0].lit() or ""):
            as_read(args[0])

    def pycode(self, f, text, line, fatal=False):
        try:
            f.py.append((ast.parse(text), line - 1))
        except SyntaxError as e:
            if fatal:
                raise Fatal(f"{f.rel}:{e.lineno}: Python does not parse: {e.msg}")
            f.stop(line, f"Python code does not parse: {e.msg}")
            return
        self.py_bind_guard(f, text, f.py[-1][0], line)
        start = None  # R4: a Python statement = its logical line
        for t in tokenize.generate_tokens(io.StringIO(text).readline):
            if t.start[0] < t.end[0]:  # a token over lines = a string: its newlines are literal
                f.lit.update(range(t.start[0] + line - 1, t.end[0] + line - 1))
            if t.type == tokenize.NEWLINE and start is not None:
                f.joins.update(range(start + line - 1, t.start[0] + line - 1))
                start = None
            elif start is None and t.type not in PY_LAYOUT:
                start = t.start[0]

    # (8)(b) wrappers, "$@" forwarders, predicates
    def wrappers(self):
        """A wrapper = a function running "$@" as a command; its forwarded index = 1 + the shifts before it. A shift
        in a branch, a loop or with a computed count before that "$@" stops (only there: it moves the index)."""
        self.funcs, self.wrap = {}, {}
        for f in self.files:
            for c in f.cmds:
                if c.func:
                    self.funcs.setdefault(c.func, []).append((f, c))
        for fn, body in self.funcs.items():
            body.sort(key=lambda fc: fc[1].line)
            shifts, bad = 0, None
            for f, c in body:
                if c.pname == "shift" and c.func == fn:
                    a = c.words[c.cw + 1:]
                    n = a[0].lit() if a else "1"
                    if c.ctrl or c.loop or not (n or "").isdigit():
                        bad = bad or (f, c.line)
                    else:
                        shifts += int(n)
                if c.atcmd:
                    if bad:
                        bad[0].stop(bad[1], "shift in a branch, a loop or with a computed count")
                        self.wrap.pop(fn, None)
                        break
                    self.wrap[fn] = 1 + shifts

    def structure(self):
        """The "$@" forwarders, to a fixpoint (the set only grows, so the loop ends)."""
        while True:
            before = len(self.fwd)
            for fn, body in self.funcs.items():
                for _, c in body:
                    prog = c.fwdprog[0] if c.fwdprog else c.pname
                    if c.kind == "cmd" and prog and prog not in FS | BUILTIN | MSG and \
                            (prog not in self.funcs or prog in self.wrap or prog in self.fwd) and \
                            any(p[0] == "V" and p[1] == "@" for w in c.words[c.cw + 1:] for p in flat(w.parts)):
                        self.fwd.add(fn)
            if len(self.fwd) == before:
                return

    # the taint fixpoint
    def taint(self):
        self.ident_assigned = set()
        for f in self.files:
            for c in f.cmds:
                for name, val in c.assigns:
                    if val.lit() is not None and IDENT.match(val.lit()):
                        self.ident_assigned.add(name)
        while True:  # every set only grows, so the loop ends
            before = self.size()
            for f in self.files:
                for kind, name, val in f.outputs:
                    if any(self.expr_taint(m) for m in re.findall(r"\$\{\{(.*?)\}\}", val, re.DOTALL)):
                        (self.gd.add(name) if kind == "env" else self.ghout.add(f"{kind}.{name}"))
                for c in f.cmds:
                    gated = any(self.g_row(f, g) for g in c.ctrl)  # workflow step outputs only
                    for name, val in c.assigns:
                        arr = val.parts and val.parts[-1][0] == "ARR"
                        t = ("D" if any(self.wtaint(f, e, c.func) for e in val.parts[-1][1]) else None) if arr \
                            else self.wtaint(f, val, c.func)
                        self.mark(f, name, t)
                    if c.kind == "for" and c.var and any(self.wtaint(f, w, c.func) for w in c.words):
                        self.mark(f, c.var, "D")
                    if c.kind == "cmd" and c.pname:
                        callee, args = c.fwdprog if c.fwdprog else (c.pname, c.words[c.cw + 1:])
                        if callee in self.funcs:
                            for n, a in enumerate(args, 1):
                                if self.wtaint(f, a, c.func) == "D" and not getattr(a, "reads", None):
                                    self.fd.add(f"{callee}:{n}")
                        if c.step and any(any(v[1] == "GITHUB_OUTPUT" for v in vparts(r[2].parts))
                                          for r in c.redirs):
                            for a in args:
                                m = re.match(r"([\w-]+)=", "".join(p[1] for p in flat(a.parts)
                                                                   if p[0] in ("L", "E", "Q")))
                                if m and (gated or self.wtaint(f, a, c.func)):
                                    self.ghout.add(f"steps.{c.step}.outputs.{m.group(1)}")
                    if c.func and c.func not in self.pred and self.g_row(f, c):
                        self.pred.add(c.func)
                for tree, _ in f.py:
                    for node in ast.walk(tree):
                        if isinstance(node, (ast.Assign, ast.AnnAssign, ast.AugAssign, ast.For, ast.comprehension,
                                             ast.NamedExpr)):
                            val = getattr(node, "value", None) or getattr(node, "iter", None)
                            if val is not None and (self.py_t(f, val) or self.py_litset(val)):
                                for t in (node.targets if isinstance(node, ast.Assign) else [node.target]):
                                    f.local_d.update(n.id for n in ast.walk(t) if isinstance(n, ast.Name))
            if self.size() == before:
                return

    def size(self):
        return (len(self.gd), len(self.gp), len(self.fd), len(self.ghout), len(self.pred),
                sum(len(f.local_d) + len(f.local_p) for f in self.files))

    def mark(self, f, name, t):
        if t:
            up = name == name.upper()
            ((self.gd if up else f.local_d) if t == "D" else (self.gp if up else f.local_p)).add(name)

    def g_row(self, f, c):
        if c.kind == "case":
            return bool(c.words) and bool(self.wtaint(f, c.words[0], c.func))
        if c.kind == "pat":
            lits = [w.lit() for w in c.words]
            if any(x in self.ident for x in lits):
                return True
            subj = c.case.words[0] if c.case and c.case.words else None
            return bool(subj and self.wtaint(f, subj, c.func)) and lits != ["*"]
        if c.kind == "arith":
            return c.cond and self.arith_reads(f, c.text, c.func)
        if c.kind != "cmd" or not c.pname:
            return False
        args = c.words[c.cw + 1:]
        ts = [self.wtaint(f, a, c.func) for a in args]
        if c.pname in ("[", "[[", "test"):
            return "D" in ts or any(a.lit() in self.ident for a in args) or \
                ("P" in ts and any(a.lit() in ("=", "==", "!=", "=~") for a in args))
        return c.cond and c.pname not in MSG and ("D" in ts or c.pname in self.pred)

    def arith_reads(self, f, text, func):
        self.cur_func = func
        return any(self.tname(f, n) == "D" for n in re.findall(r"(?<![\w])\$?\{?([A-Za-z_]\w*)", text))

    # ---- the closed world: SCOPE, BIND and the channel table (one clause per cell; ids in the comments)
    @staticmethod
    def words_of(c):
        return c.words + [a[1] for a in c.assigns] + [r[2] for r in c.redirs] + \
            [Word(r[3]["parts"], r[3]["line"]) for r in c.redirs if r[3]]

    @classmethod
    def atexts(cls, c):
        """The arithmetic texts of a command: `(( ))`, `let` operands and every `$(( ))` in its words."""
        return ([c.text] if c.kind == "arith" else []) + c.arith + \
            [p[1] for w in cls.words_of(c) for p in subparts(w.parts) if p[0] == "A"]

    @classmethod
    def reads_state(cls, c):
        """A read of the shell's state of the statements before: $? $_ PIPESTATUS BASH_*."""
        return any(v[1] in STATE for w in cls.words_of(c) for v in vparts(w.parts)) or \
            any(re.search(r"\$\{?[?_]|PIPESTATUS|BASH_(REMATCH|ARGV|ARGC|COMMAND)", t) for t in cls.atexts(c))

    @staticmethod
    def wout(c):
        """The redirects that take stdout (to a file or a descriptor other than 2)."""
        return [r for r in c.redirs if re.fullmatch(r"1?(?:>|>>|>\|)|&>>?", r[1]) or
                (re.fullmatch(r"1?>&", r[1]) and r[2].lit() != "2")]

    @staticmethod
    def wfile(c):
        """The redirects that write a file (any `>` form but a descriptor copy or close)."""
        return [r for r in c.redirs if ">" in r[1] and not (r[1].endswith(">&") and re.fullmatch(r"\d+|-", r[2].lit()
                                                                                                 or ""))]

    def taken(self, c, f=None):
        """Its stdout goes to a capture, a pipe or a redirect, its own or its enclosing compound's; with its file f
        given, also a call of a function whose stdout is taken (capf)."""
        return c.incap or c.pipeout or bool(self.wout(c)) or any(self.wout(e) for e in c.encl) or \
            (f is not None and (f.rel, c.func) in self.capf)

    @staticmethod
    def teelog(c):
        """A bare `exec > >(tee -a WORD)`, optionally `2>&1`: the script's own diagnostic log (taken by nothing)."""
        r = c.redirs
        if not r or r[0][1] != ">" or [(x[1], x[2].lit()) for x in r[1:]] not in ([], [(">&", "1")]):
            return False  # the fd digit is not part of the op: `2>&1` is (">&", "1")
        p = r[0][2].parts
        return len(p) == 1 and p[0][0] == "C" and [t[0] for t in p[0][1]] == ["W"] * 3 and \
            [t[1].lit() for t in p[0][1][:2]] == ["tee", "-a"]

    @staticmethod
    def brace_prog(c):
        """find -exec / -execdir or xargs whose program word is `{}` (xargs is a prefix: its program is the command
        word, resolve)."""
        lits = [w.lit() for w in c.words[c.cw + 1:]]
        return c.pname == "{}" or (c.pname == "find" and any(lits[k] in ("-exec", "-execdir") and lits[k + 1] == "{}"
                                                             for k in range(len(lits) - 1)))

    @staticmethod
    def tail(w):
        """The literal last path part of a word (None when the word ends in an expansion)."""
        parts = list(flat(w.parts))
        if not parts or parts[-1][0] not in ("L", "Q"):
            return None
        k = len(parts)
        while k and parts[k - 1][0] in ("L", "Q"):
            k -= 1
        text = "".join(p[1] for p in parts[k:])
        return text.rsplit("/", 1)[-1] if k == 0 or "/" in text else None

    def mentions(self, f, c):
        """(m): a key, an identity literal or a tainted name as any token."""
        self.cur_func = c.func
        ws = self.words_of(c)
        if any(self.wtaint(f, w, c.func) for w in ws) or any(self.tname(f, n) for n, _ in c.assigns):
            return True
        if (c.var and self.tname(f, c.var)) or any(self.arith_reads(f, t, c.func) for t in self.atexts(c)):
            return True
        return any(k in self.keys for w in ws for k in KEYTOK.findall(w.lit() or ""))

    def exit0(self, c):
        """A success end: `exit 0`, a bare `exit` or an exit with a non-literal status."""
        a = c.words[c.cw + 1:]
        return c.kind == "cmd" and c.pname == "exit" and (not a or a[0].lit() in (None, "0"))

    @staticmethod
    def callee(c):
        """The program a command runs: a forwarder's forwarded program, else its command word."""
        return c.fwdprog[0] if c.fwdprog else c.pname

    def defs_of(self, f, name):
        """The definitions (file, name) a call of name in f may run: those in the files joined to f by source lines
        (either way, transitively: two files sourcing one file are joined too); every definition of the name in the
        scan when they have none or the name is exported (`export -f`)."""
        defs = {g.rel for g, _ in self.funcs.get(name or "", [])}
        near = set() if name in self.exported else defs & self.shell.get(f.rel, {f.rel})
        return {(rel, name) for rel in near or defs}

    def callers(self, keys):
        """keys (file, function) and every function that calls one of them, to a fixpoint."""
        keys = set(keys)
        while True:
            more = {(f.rel, c.func) for f in self.files for c in f.cmds if c.func and
                    (f.rel, c.func) not in keys and self.defs_of(f, self.callee(c)) & keys}
            if not more:
                return keys
            keys |= more

    def world(self):
        """The facts the scope and the table read, fixed for the scan: the files each file sources, exit-0
        callables and captured functions (by the definition a call runs), captured scripts (SCRIPT-TERM), exported
        names, the sourcers of each file."""
        sh = [f for f in self.files if f.cmds]
        self.sourcers = {}  # file rel -> [(sourcing file, its source command)]
        stems = {f.rel.rsplit("/", 1)[-1]: f.rel for f in self.files}
        self.shell = {f.rel: {f.rel} for f in self.files}  # file rel -> the files that share its shell
        for f in sh:
            for c in f.cmds:
                if c.pname in (".", "source") and len(c.words) > c.cw + 1:
                    rel = stems.get(self.tail(c.words[c.cw + 1]) or "")
                    if rel:
                        self.sourcers.setdefault(rel, []).append((f, c))
                        joined = self.shell[f.rel] | self.shell[rel]
                        for r in joined:
                            self.shell[r] = joined
        self.exported = set()
        for f in sh:
            for c in f.cmds:
                ops = c.words[c.cw + 1:]
                if c.pname == "export" or (c.pname in ("declare", "typeset", "local") and
                                           any(re.fullmatch(r"-\w*x\w*", w.lit() or "") for w in ops)):
                    self.exported |= {split_assign(w)[0] if lead_assign(w) else w.lit() for w in ops} - {None}
        self.exitf = self.callers({(f.rel, c.func) for f in sh for c in f.cmds if c.func and self.exit0(c)})
        self.capf = {k for f in sh for c in f.cmds if self.taken(c) for k in self.defs_of(f, c.pname)}
        while True:  # what a captured function calls is captured too
            more = {k for f in sh for c in f.cmds if (f.rel, c.func) in self.capf
                    for k in self.defs_of(f, c.pname)} - self.capf
            if not more:
                break
            self.capf |= more
        self.scopefree()

    def scopefree(self):
        """On every line, in scope or not: the scripts an in-tree line runs with its stdout taken (SCRIPT-TERM: by the
        command word's literal last path part, an interpreter's literal script operand, or the literal last path part
        of any word or redirect word of a taken line; a Python subprocess / os call naming one), the ambiguous
        interpreter lines, an `exec` redirecting output to a file or a pipe but the tee log, a taken line running
        files it does not name, O.inst, and `set -a`."""
        scripts = {f.rel: re.sub(r"\.(sh|py)\Z", "", f.rel.rsplit("/", 1)[-1]) for f in self.files
                   if f.kind in ("sh", "py") and not f.rel.startswith(".github/")}
        base = {rel: rel.rsplit("/", 1)[-1] for rel in scripts}
        self.captured = set()
        for f in self.files:
            for tree, _ in f.py:  # a Python subprocess / os call naming a tree script in a literal string
                for n in ast.walk(tree):
                    fn = getattr(n, "func", None)
                    if isinstance(fn, ast.Attribute) and isinstance(fn.value, ast.Name) and fn.value.id in PY_RUN and \
                            PY_RUN[fn.value.id].match(fn.attr):
                        names = {t.rsplit("/", 1)[-1] for a in n.args + [k.value for k in n.keywords]
                                 for x in [a] + list(getattr(a, "elts", []))
                                 if isinstance(x, ast.Constant) and isinstance(x.value, str) for t in x.value.split()}
                        self.captured |= {rel for rel, b in base.items() if b in names}
            for c in f.cmds:
                if c.kind == "cmd" and not c.pname and [w.lit() for w in c.words] == ["exec"] and self.wout(c) and \
                        not self.teelog(c):
                    f.stop(c.line, "exec redirects output to a file or a pipe (only the tee log "
                                   "`exec > >(tee -a FILE)`, with or without `2>&1`, is not followed)")
                if c.kind != "cmd" or not c.pname:
                    continue
                if self.taken(c, f):  # named on a taken line; one running files it does not name stops
                    names = {self.tail(w) for w in c.words + [r[2] for r in c.redirs]}
                    self.captured |= {rel for rel, b in base.items() if b in names}
                    if c.pname == "run-parts" or self.brace_prog(c):
                        f.stop(c.line, "runs files it does not name")
                ops = c.words[c.cw + 1:]
                if c.pname == "set" and any(w.lit() in ("-a", "allexport") or re.fullmatch(r"-\w*a\w*", w.lit() or "")
                                            for w in ops):  # cell P' (set -a anywhere)
                    f.stop(c.line, "set -a / allexport")
                part = c.pname
                if c.pname in PYS | SHELLS:  # cell M / P4 SCRIPT-TERM: an interpreter's script operand
                    lits = [w.lit() for w in ops]
                    first = next((w for w in ops if not (w.lit() or "").startswith("-")), None)
                    if any(x in ("-m",) or re.fullmatch(r"-\w*c", x or "") for x in lits) or \
                            (first is not None and self.tail(first) is None):
                        # an ambiguous interpreter line with its stdout taken; in scope it is also cell A' when
                        # captured (build-images.yml:291 `got=$(python3 -c ..)`: one I row holds both STOPs)
                        if self.taken(c):
                            f.stop(c.line, f"{c.pname} with a non-literal script, -c or -m, its output taken")
                        continue
                    part = self.tail(first) if first is not None else None
                if part and self.taken(c):
                    self.captured |= {rel for rel, stem in scripts.items() if stem in part}
                if c.pname in ("install", "cp", "mv", "ln") and len(ops) >= 2:  # cell O.inst
                    dest = self.tail(ops[-1]) or ""
                    for w in ops[:-1]:
                        name = self.tail(w) or ""
                        for rel, stem in scripts.items():
                            if name == rel.rsplit("/", 1)[-1] and stem not in dest and \
                                    "/" not in (w.lit() or "/x")[-1:]:
                                f.stop(c.line, f"{name} installed under a name without its stem")
        while True:  # a sourced file writes to its sourcer's stdout
            more = {rel for rel, srcs in self.sourcers.items() if any(g.rel in self.captured for g, _ in srcs)}
            if more <= self.captured:
                break
            self.captured |= more

    def bind(self, f, c):
        """BIND: the names a statement binds or changes (an env prefix on an external program or an `env NAME=..`
        argument binds only the child's environment)."""
        p, ops = c.pname, c.words[c.cw + 1:]
        # bash: a prefix on a function or a special builtin binds this shell too
        child = bool(c.words) and p and p not in SPECIAL and p not in self.funcs
        out = set() if child else {n for n, _ in c.assigns}  # assign
        lits = [w.lit() for w in c.words]
        if "env" in lits:  # `env NAME=..` binds env's child only
            out -= {split_assign(w)[0] for w in c.words[lits.index("env") + 1:] if lead_assign(w)}
        ws = [w.lit() for w in ops]
        if p in ("local", "declare", "typeset", "readonly", "export"):  # decl
            out |= {split_assign(w)[0] if lead_assign(w) else w.lit() for w in ops
                    if not (w.lit() or "").startswith("-")}
        elif p in OPTARG:  # read family
            skip = False
            for x in ws:
                if skip or (x or "").startswith("-"):
                    skip = not skip and len(x or "") == 2 and x[1] in OPTARG[p]
                    continue
                out.add(x)
        elif (p == "printf" and ws[:1] == ["-v"] or p == "getopts") and len(ws) > 1:  # printf -v NAME, getopts S NAME
            out.add(ws[1])
        elif p == "select" and ws:  # loop var (select)
            out.add(ws[0])
        elif p == "[[" and "=~" in ws:  # FORMS: [[ =~ ]] sets BASH_REMATCH
            out.add("BASH_REMATCH")
        if c.var:  # loop var (for)
            out.add(c.var)
        out |= {v[1] for w in self.words_of(c) for v in vparts(w.parts) if v[2] in (":=", "=")}  # binding expansion
        texts = self.atexts(c) + ([" ".join(x or "" for x in ws)] if p == "let" else [])
        out |= {a or b for t in texts for a, b in ARITH_SET.findall(t)}  # arithmetic
        return {n for n in out if n and IDENT.match(n)}

    def scope(self):
        """SCOPE (a)-(e) to a fixpoint: self.sc = the statements in scope, self.gated = those in scope by a branch,
        a loop, a gated callable or the rest after an early end in scope."""
        sh = [f for f in self.files if f.cmds]
        ment = {id(c): self.mentions(f, c) for f in sh for c in f.cmds}
        grow = {id(c): bool(self.g_row(f, c)) for f in sh for c in f.cmds}
        pos = {id(c): (c.line, k) for f in sh for k, c in enumerate(f.cmds)}
        prev, last = {}, {}  # (s): a state read ($?, PIPESTATUS ..) -> the statement before it in its function
        for f in sh:
            for c in f.cmds:
                if self.reads_state(c) and (f.rel, c.func) in last:
                    prev[id(c)] = last[(f.rel, c.func)]
                last[(f.rel, c.func)] = (f, c)
        sc, gated, own, gfun, rest = set(), set(), set(), set(), set()
        while True:  # every set only grows
            n = (len(sc), len(own), len(gfun), len(rest))
            # tainted callables: a function with a statement in scope, and every function calling one (transitive:
            # its status is the callee's); variant ends: a function whose success end sits in its own branch, loop or
            # rest in scope ((a) (b) (e), not (d) alone, which every call of it shares), and every function calling one
            tcall = self.callers({(f.rel, c.func) for f in sh for c in f.cmds if c.func and id(c) in sc})
            vend = self.callers({(f.rel, c.func) for f in sh for c in f.cmds if c.func and id(c) in own and
                                 self.exit0(c) and not self.xchild(f, c)})
            for f in sh:
                for c in f.cmds:
                    callee = self.callee(c)
                    o = any(grow[id(h)] or id(h) in sc for h in c.ctrl) or \
                        any(id(h) in sc for h in c.forheads) or id(c) in rest  # (a) (b) (e)
                    g = o or (f.rel, c.func) in gfun  # (d)
                    m = ment[id(c)] or any(id(x) in sc for x in c.pipefrom) or \
                        any(id(x) in sc for w in self.words_of(c) for p in subparts(w.parts) if p[0] == "C"
                            for x in p[3]) or \
                        (self.defs_of(f, callee) & tcall and (c.cond or self.taken(c))) or \
                        (c.kind == "cmd" and self.defs_of(f, callee) & vend) or \
                        (id(c) in prev and (id(prev[id(c)][1]) in sc or
                                            self.defs_of(prev[id(c)][0], self.callee(prev[id(c)][1])) & tcall))
                    # (m) (c), a tainted callable's St / O, a variant end's call, (s) after a statement in scope or
                    # a tainted callable's call
                    if not (g or m):
                        continue
                    sc.add(id(c))
                    if g:
                        gated.add(id(c))
                    if o:
                        own.add(id(c))
                    gfun |= self.defs_of(f, c.pname) | self.defs_of(f, callee)  # (d)
                    if c.pname in ("return", "break", "continue") or self.xok(f, c, gated):  # (e)
                        rest |= self.rest_of(f, c, pos)
            if (len(sc), len(own), len(gfun), len(rest)) == n:
                break
        self.sc, self.gated = sc, gated

    def xok(self, f, c, gated):
        """A success end in scope: a direct one in a gated region (not only a child's), or an exit-0 callable's call."""
        return (self.exit0(c) and id(c) in gated and not self.xchild(f, c)) or \
            (c.kind == "cmd" and bool(self.defs_of(f, self.callee(c)) & self.exitf))

    def xchild(self, f, c):
        """An exit that ends only a child: in a subshell, a `$(..)`, a pipeline stage, a captured or piped function."""
        return c.sub or c.pipeout or bool(c.pipefrom) or (f.rel, c.func) in self.capf

    def rest_of(self, f, c, pos):
        """(e): what runs after c on one outcome only: the rest of its loop body (break / continue), else of its
        function or file top level, and after each `source` of a file whose top level ends."""
        after = [d for d in f.cmds if pos[id(d)] > pos[id(c)]]
        if c.pname in ("break", "continue"):
            lp = c.loops[-1] if c.loops else None
            return {id(d) for d in after if lp is not None and any(y is lp for y in d.loops)}
        out = {id(d) for d in after if d.func == c.func}
        if c.func is None:
            for g, s in self.sourcers.get(f.rel, []):
                out |= {id(d) for d in g.cmds if pos.get(id(d), (0, 0)) > pos.get(id(s), (0, 0)) and d.func == s.func}
        return out

    def closure(self):
        """SCOPE and BIND together to a fixpoint (a newly tainted name brings its mentions into scope)."""
        self.world()
        while True:
            before = self.size()
            self.scope()
            self.py_scope()  # its BIND goes straight to the file's names
            for f in self.files:
                for c in f.cmds:
                    if id(c) in self.sc:
                        for n in self.bind(f, c):
                            self.mark(f, n, "D")
            if self.size() == before:
                return
            self.taint()

    def cell(self, f, c, add):
        """The channel table for one statement in scope: no row, a row, or a STOP."""
        def stop(form):
            f.stop(c.line, form)
        p, ops, ws = c.pname, c.words[c.cw + 1:], self.words_of(c)
        callee = c.fwdprog[0] if c.fwdprog else p
        gated, mt = id(c) in self.gated, self.mentions(f, c)
        # cell F8 (a redirect write: target or content) is a row on every path, so it is decided before any return
        if [r for r in self.wfile(c) if gated or self.wtaint(f, r[2], c.func)] or \
                [r for r in c.redirs if r[3] and self.wtaint(f, Word(r[3]["parts"], r[3]["line"]), c.func)] or \
                [r for r in c.redirs if r[1] == "<<<" and self.wtaint(f, r[2], c.func)]:
            add("S", c.line)
        texts = self.atexts(c)
        if any(v[2] in (":=", "=") for w in ws for v in vparts(w.parts)) or \
                any(ARITH_SET.search(t) for t in texts) or p == "let":  # cell B*
            return stop("a binding expansion or an arithmetic assignment in scope")
        if self.reads_state(c):  # cell G'
            return stop("a read of $? $_ PIPESTATUS BASH_* in scope")
        if c.kind in ("case", "pat"):  # cell G (a case head; a pattern is covered by its head's row)
            return None if c.kind == "pat" or self.g_row(f, c) else stop("a case head in scope that is not a G row")
        if c.kind == "for":  # cell B (T: BIND taints the var; its body is gated: (b))
            if not c.forin and c.func and any(k.startswith(f"{c.func}:") for k in self.fd):  # cell B.Po
                return stop("`for NAME` over the positionals in a function with a tainted $N")
            return None
        if c.kind == "arith":  # cell G (an arithmetic condition) / P' (any other arithmetic command)
            return None if self.g_row(f, c) else stop("an arithmetic command in scope")
        if self.g_row(f, c):  # cell G (the row is added by cmd_rows)
            return None
        if c.cond and c.pipefrom and any(id(x) in self.sc for x in c.pipefrom):  # cell P.In St / G.PL
            return add("G", c.line)
        if any(not self.plain(v) for _, v in c.assigns):  # cell A'
            return stop("an assignment that is not a plain one in scope")
        if not c.words:  # cell A (T by BIND), A.En
            return add("S", c.line) if any(n in self.exported for n, _ in c.assigns) else None
        if self.xok(f, c, self.gated) and (p == "exit" or self.defs_of(f, callee) & self.exitf):  # cell X-ok
            return stop("a success end in scope (exit 0, bare exit, non-literal exit, an exit-0 callable)")
        if p == "exit":  # cell X-fail (GH) / X'
            return stop("an exit in scope that ends only a child or has a non-literal status") \
                if self.xchild(f, c) or (ops and ops[0].lit() is None) else None
        if p in MSG and callee == p:  # cell M
            if p == "printf" and ops[:1] and ops[0].lit() == "-v":
                return stop("printf -v in scope")
            term = not self.taken(c) and all(r[1] in (">&", "1>&") and r[2].lit() == "2" for r in c.redirs) and \
                (f.rel, c.func) not in self.capf and f.rel not in self.captured
            return None if term else add("S", c.line)
        if callee in self.funcs:  # cell F3 / F3' (its body is gated: (d))
            if any(id(x) in self.sc for x in c.pipefrom) or \
                    [r for r in c.redirs if r[1] in ("<<", "<<-", "<<<") and (mt or gated)]:  # cell P.In'
                return stop("an in-scan function reading a tainted stdin")
            # cell F3.O redirected; cell F3.Fw: a "$@" forwarder hands the words to a program outside the scan,
            # so its call is an S row when it mentions a tainted value or sits in a gated region
            return add("S", c.line) if self.wout(c) or (callee in self.fwd and (mt or gated)) else None
        if p in ("[", "[[", "test"):  # cell N (test not a G row)
            return stop("a test with a tainted word that is not a G row") if mt else None
        if p in NOBIND:  # cell N
            return None
        if p in ("local", "declare", "typeset", "readonly", "export"):  # cell A (decl) / A' / P.En (export)
            if any((w.lit() or "").startswith("-") and w.lit() not in FORMS["decl"] or (lead_assign(w) and not self.plain(split_assign(w)[1]))
                   or (not lead_assign(w) and w.lit() is None) for w in ops):
                return stop("a declaration with an option or a value that is not plain in scope")
            if p == "export" and any(self.wtaint(f, w, c.func) or
                                     self.tname(f, split_assign(w)[0] if lead_assign(w) else w.lit())
                                     for w in ops):
                return add("S", c.line)
            names = {split_assign(w)[0] if lead_assign(w) else w.lit() for w in ops}
            return add("S", c.line) if names & self.exported else None  # cell A.En: an exported name
        if p in ("return", "break", "continue"):  # cell C
            return stop("return / break / continue in scope")
        if p in BUILTIN or p == "select":  # cell P' / B'
            return stop(f"{p} in scope")
        return add("S", c.line)  # cell P (a program: a tainted word or env prefix (P.En), a tainted stdin, gated)

    def formcheck(self, c):
        """FORMS: the forms of a statement that FORMS does not hold (result() reports them for statements in scope)."""
        out = []
        for w in self.words_of(c):
            for v in vparts(w.parts):
                if v[2] not in FORMS["op"]:
                    out.append(FORM_NAME.get(v[2], f"${{name{v[2]}..}}"))
                if v[5] is not None and v[5] not in FORMS["subscript"]:
                    out.append(f"subscript ${{name[{v[5]}]}}")
        out += [f"arithmetic (( {t.strip()} ))" for t in self.atexts(c)
                if not ARITH_FORM.fullmatch(t) and not ARITH_SET.search(t)]  # an assignment there: cell B*
        if c.pname == "[[":
            out += [f"[[ {x} ]]" for x in (w.lit() for w in c.words[c.cw + 1:])
                    if x and re.fullmatch(r"-[a-z]{2}", x) and x not in FORMS["test"]]
        return out

    def plain(self, v):
        """Cell A: literals, $name ${name} ${name op ..} (op :- - :+ + :? ?), an empty array () only."""
        return all(p[0] in ("L", "S", "I") or p == ("ARR", []) or (p[0] == "V" and (p[2] == "" or p[2] in XOPS - {":=", "="}) and not p[5])
                   for p in flat(v.parts))

    # Python
    def py_t(self, f, e):
        for n in ast.walk(e):
            if isinstance(n, ast.Name) and (n.id.upper() in self.ukeys or n.id in f.local_d):
                return True
            if isinstance(n, ast.Attribute) and n.attr.upper() in self.ukeys:
                return True
            if isinstance(n, ast.Constant) and isinstance(n.value, str) and n.value in self.keys:
                return True
        return False

    def py_ident(self, e):
        return any(isinstance(n, ast.Constant) and isinstance(n.value, str) and n.value in self.ident
                   for n in ast.walk(e))

    def py_litset(self, e):
        return isinstance(e, (ast.Tuple, ast.List, ast.Set, ast.Dict)) and self.py_ident(e)

    def py_rows(self, f, tree, off, add):
        calls = {id(n.func) for n in ast.walk(tree) if isinstance(n, ast.Call)}
        owners = {id(n.value) for n in ast.walk(tree) if isinstance(n, ast.Attribute)}
        for node in ast.walk(tree):
            tests = []
            ln = getattr(node, "lineno", 1) + off
            if isinstance(node, ast.Import) and any(a.asname and a.name.split(".")[0] in PY_MODS for a in node.names):
                f.stop(ln, "Python import of a sink module under another name")
            if isinstance(node, ast.ImportFrom) and (node.module or "").split(".")[0] in PY_MODS:
                f.stop(ln, "Python from-import of a sink module")
            if isinstance(node, ast.Name) and isinstance(node.ctx, ast.Load) and id(node) not in calls and (
                    node.id in PY_STOP or (node.id in PY_MODS and id(node) not in owners)):
                f.stop(ln, f"Python {node.id} used as a value")
            if isinstance(node, ast.Attribute) and isinstance(node.value, ast.Name) and id(node) not in calls and \
                    node.value.id in PY_RUN and PY_RUN[node.value.id].match(node.attr):
                f.stop(ln, f"Python {node.value.id}.{node.attr} used as a value")
            if isinstance(node, (ast.If, ast.While, ast.IfExp, ast.Assert)):
                tests = [node.test]
            elif isinstance(node, ast.comprehension):
                tests = list(node.ifs)
            elif isinstance(node, ast.Match):
                tests = [node.subject]
                for case in node.cases:
                    for p in ast.walk(case.pattern):
                        if isinstance(p, ast.MatchValue) and self.py_ident(p.value):
                            add("G", p.lineno + off)
            elif isinstance(node, (ast.Compare, ast.BoolOp)):
                tests = [node]
            for t in tests:
                if self.py_t(f, t) or self.py_ident(t):
                    add("G", t.lineno + off)
            if isinstance(node, (ast.Assign, ast.AnnAssign, ast.For)):
                val = getattr(node, "value", None) or getattr(node, "iter", None)
                if val is not None and self.py_litset(val):
                    add("L", node.lineno + off)
            if isinstance(node, ast.Call):
                fn = node.func
                fname = fn.id if isinstance(fn, ast.Name) else fn.attr if isinstance(fn, ast.Attribute) else None
                owner = fn.value.id if isinstance(fn, ast.Attribute) and isinstance(fn.value, ast.Name) else None
                if (isinstance(fn, ast.Name) and fname in PY_STOP) or (owner, fname) == ("importlib", "import_module"):
                    f.stop(node.lineno + off, f"Python {fname}()")
                if isinstance(fn, ast.Name) and fname in ("getattr", "setattr", "delattr", "hasattr") and \
                        not (len(node.args) > 1 and isinstance(node.args[1], ast.Constant)
                             and isinstance(node.args[1].value, str)):
                    f.stop(node.lineno + off, f"Python {fname}() with a computed name")
                if isinstance(fn, ast.Name) and fname in ("getattr", "setattr", "delattr", "hasattr") and node.args \
                        and isinstance(node.args[0], ast.Name) and node.args[0].id in PY_MODS:
                    f.stop(node.lineno + off, f"Python {fname}() on a sink module")
                if owner in ("builtins", "__builtins__") and fname in PY_STOP:
                    f.stop(node.lineno + off, f"Python {owner}.{fname}()")
                if owner == "subprocess" or (owner == "os" and PY_RUN["os"].match(fname or "")):
                    a0 = node.args[0] if node.args else None
                    if not (isinstance(a0, ast.Constant) or (isinstance(a0, (ast.List, ast.Tuple)) and a0.elts
                                                             and isinstance(a0.elts[0], ast.Constant))):
                        f.stop(node.lineno + off, f"Python {owner}.{fname}() with a computed command")
                    elif any(self.py_t(f, a) for a in node.args):
                        add("S", node.lineno + off)
        for st in ast.walk(tree):
            if isinstance(st, ast.stmt) and id(st) in f.py_sc:
                self.cell_py(f, st, off, add)

    # ---- the closed world, Python (per file: names, the file's functions)
    def py_scope(self):
        """SCOPE and BIND for Python statements: a statement mentioning a key, an identity literal or a tainted name;
        the bodies of an in-scope head; the rest after an early end in scope; the body of a function of the file
        called from scope (a tainted argument taints its parameters)."""
        for f in self.files:
            f.py_sc, f.py_ctx = set(), {}
            for tree, _ in f.py:
                defs = {n.name: n for n in ast.walk(tree) if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef))}
                mods = {(a.asname or a.name).split(".")[0] for n in ast.walk(tree) if isinstance(n, ast.Import)
                        for a in n.names} | {a.asname or a.name for n in ast.walk(tree)
                                             if isinstance(n, ast.ImportFrom) for a in n.names}
                gfn = set()
                while True:  # every set only grows
                    n = (len(f.py_sc), len(gfn), len(f.local_d))
                    self.py_block(f, tree.body, False, defs, mods, gfn, False, False)
                    if (len(f.py_sc), len(gfn), len(f.local_d)) == n:
                        break

    @staticmethod
    def py_head(st):
        """A statement's head (CLOSING RULE, generic over ast.stmt): every AST child of every field but its
        statement lists PY_BODIES, plus each handler's type and each case's pattern and guard. The self-test fails
        on a statement class with a statement list outside PY_BODIES, or when the read misses a known list
        (py_bodies_guard)."""
        out = [x for name, v in ast.iter_fields(st) if name not in PY_BODIES
               for x in (v if isinstance(v, list) else [v]) if isinstance(x, ast.AST)]
        out += [h.type for h in getattr(st, "handlers", []) if h.type is not None]
        return out + [x for c in getattr(st, "cases", []) for x in (c.pattern, c.guard) if x is not None]

    @staticmethod
    def py_params(a, tainted=None):
        """A def's or lambda's parameters; with `tainted`, only those whose default is tainted."""
        ps = [p for p in a.posonlyargs + a.args + a.kwonlyargs + [a.vararg, a.kwarg] if p]
        if tainted is None:
            return {p.arg for p in ps}
        pos = a.posonlyargs + a.args
        pairs = list(zip(pos[len(pos) - len(a.defaults):], a.defaults)) + list(zip(a.kwonlyargs, a.kw_defaults))
        return {p.arg for p, d in pairs if d is not None and tainted(d)}

    def py_bind_guard(self, f, text, tree, line):
        """BIND CLOSING RULE guard, from CPython's own binder: every name symtable marks assigned, parameter or
        imported in any scope of the code is named by a BIND clause (py_binds, parameters, except-as), classed no
        value (def, class, import, type alias and type parameter names, `del` targets) or expression-local
        (comprehension targets, lambda parameters: the statement holding them is the cell); compared per file by
        name. Any other name is Fatal."""
        named = set()
        for n in ast.walk(tree):
            if isinstance(n, ast.stmt):
                named |= self.py_binds(n, set()) | self.py_except_names(n)
            if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef, ast.Lambda)):
                named |= self.py_params(n.args)
            if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef)) or \
                    type(n).__name__ in ("TypeVar", "ParamSpec", "TypeVarTuple"):
                named.add(n.name)
            if type(n).__name__ == "TypeAlias":
                named |= self.py_root(n.name)
            if isinstance(n, (ast.Import, ast.ImportFrom)):
                named |= {(a.asname or a.name).split(".")[0] for a in n.names}
            if isinstance(n, ast.Delete):
                named |= {x for t in n.targets for x in self.py_root(t)}
            if isinstance(n, ast.comprehension):
                named |= self.py_root(n.target)
        bound, todo = set(), [symtable.symtable(text, f.rel, "exec")]
        while todo:
            t = todo.pop()
            todo += t.get_children()
            bound |= {s.get_name() for s in t.get_symbols() if not s.get_name().startswith(".") and
                      (s.is_assigned() or s.is_parameter() or s.is_imported())}
        if bound - named:
            raise Fatal(f"{f.rel}:{line}: Python binds {', '.join(sorted(bound - named))} by a form no BIND clause "
                        "names (py_bind_guard)")

    @staticmethod
    def py_except_names(st):
        """The `as` names of a Try's handlers (bound when a statement of its try body is in scope)."""
        return {h.name for h in getattr(st, "handlers", []) if h.name}

    @staticmethod
    def py_root(t):
        """The root Names of a target (an Attribute / Subscript / Starred chain, each element of a tuple or list)."""
        while isinstance(t, (ast.Attribute, ast.Subscript, ast.Starred)):
            t = t.value
        if isinstance(t, (ast.Tuple, ast.List)):
            return {n for e in t.elts for n in Scan.py_root(e)}
        return {t.id} if isinstance(t, ast.Name) else set()

    def py_binds(self, st, mods):
        """BIND (Python): Assign / AnnAssign / AugAssign / For targets (root Names), NamedExpr targets, With `as`
        names, match captures, global / nonlocal names, the root Name of a call's receiver."""
        out = set()
        tg = st.targets if isinstance(st, ast.Assign) else [st.target] if isinstance(
            st, (ast.AnnAssign, ast.AugAssign, ast.For, ast.AsyncFor)) else []
        for t in tg:
            out |= self.py_root(t)
        for e in self.py_head(st):
            for n in ast.walk(e):
                if isinstance(n, ast.NamedExpr):
                    out |= self.py_root(n.target)
        if isinstance(st, (ast.With, ast.AsyncWith)):
            out |= {n for i in st.items if i.optional_vars is not None for n in self.py_root(i.optional_vars)}
        if isinstance(st, ast.Match):
            out |= {getattr(p, a) for c in st.cases for p in ast.walk(c.pattern) for a in ("name", "rest")
                    if isinstance(getattr(p, a, None), str)}
        if isinstance(st, (ast.Global, ast.Nonlocal)):
            out |= set(st.names)
        if isinstance(st, ast.Expr) and isinstance(st.value, ast.Call) and isinstance(st.value.func, ast.Attribute):
            out |= self.py_root(st.value.func.value) - mods
        return out

    def py_block(self, f, body, gated, defs, mods, gfn, infunc, intry):
        """One statement list; returns the early end it holds in scope: "loop" (break / continue), "func"
        (return), "exit" (sys.exit) or None."""
        end = None
        for st in body:
            g = gated or end is not None
            head = self.py_head(st)
            if g or any(self.py_t(f, e) or self.py_ident(e) for e in head) or \
                    (isinstance(st, (ast.Global, ast.Nonlocal)) and any(n.upper() in self.ukeys or n in f.local_d
                                                                        for n in st.names)):  # names, not Name nodes
                f.py_sc.add(id(st))
                f.py_ctx[id(st)] = (defs, mods, infunc, intry)
                f.local_d |= self.py_binds(st, mods | self.py_loggers(f))  # a logger call is P4, not a receiver
                for e in head:
                    for n in ast.walk(e):
                        if isinstance(n, ast.Call) and isinstance(n.func, ast.Name) and n.func.id in defs:
                            gfn.add(n.func.id)  # (d)
                            d = defs[n.func.id]
                            if any(self.py_t(f, a) for a in n.args + [k.value for k in n.keywords]):
                                f.local_d |= self.py_params(d.args)
                if isinstance(st, (ast.FunctionDef, ast.AsyncFunctionDef)):  # a tainted default taints its parameter
                    f.local_d |= self.py_params(st.args, lambda d: self.py_t(f, d))
                if isinstance(st, (ast.Break, ast.Continue)):
                    end = end or "loop"
                elif isinstance(st, ast.Return):
                    end = end or "func"
                elif self.py_exit(st) is not None and not self.py_fail(st, infunc, intry):  # a success end
                    end = end or "exit"
            inner = id(st) in f.py_sc and not isinstance(st, ast.Try) and type(st).__name__ != "TryStar"
            for name in ("body", "orelse", "finalbody", "handlers", "cases"):
                for sub in getattr(st, name, []) if name in ("handlers", "cases") else [getattr(st, name, [])]:
                    block = sub.body if name in ("handlers", "cases") else sub
                    if isinstance(st, (ast.FunctionDef, ast.AsyncFunctionDef)):
                        self.py_block(f, block, st.name in gfn, defs, mods, gfn, True, False)
                        continue
                    e = self.py_block(f, block, g or inner, defs, mods, gfn, infunc,
                                      intry or (name == "body" and not hasattr(st, "test") and hasattr(st, "handlers")))
                    if e and not (e == "loop" and isinstance(st, (ast.For, ast.AsyncFor, ast.While))):
                        end = end or e
            if any(id(s) in f.py_sc for s in getattr(st, "body", [])):  # except-as: a try body statement in scope
                f.local_d |= self.py_except_names(st)
        return end

    @staticmethod
    def py_exit(st):
        """sys.exit(..) as a statement: its argument list, else None."""
        v = st.value if isinstance(st, ast.Expr) else None
        if isinstance(v, ast.Call) and isinstance(v.func, ast.Attribute) and v.func.attr == "exit" and \
                isinstance(v.func.value, ast.Name) and v.func.value.id == "sys":
            return v.args
        return None

    def py_fail(self, st, infunc, intry):
        """A failure end: sys.exit(<a str, f-string or non-zero int literal>) at module level outside a try body."""
        args = self.py_exit(st) or []
        a = args[0] if len(args) == 1 else None
        return not infunc and not intry and (isinstance(a, ast.JoinedStr) or (isinstance(a, ast.Constant) and (
            isinstance(a.value, str) or (type(a.value) is int and a.value != 0))))

    def py_plain(self, v):
        """Cell P1: a Name, a constant, an f-string of Names, a literal-key environ read; P3: a Compare / BoolOp."""
        if isinstance(v, (ast.Name, ast.Constant, ast.Compare, ast.BoolOp)):
            return True
        if isinstance(v, ast.JoinedStr):
            return all(isinstance(x, ast.Constant) or (isinstance(x, ast.FormattedValue) and
                                                       isinstance(x.value, ast.Name) and x.format_spec is None)
                       for x in v.values)
        env = lambda e: isinstance(e, ast.Attribute) and e.attr == "environ" and isinstance(e.value, ast.Name) and \
            e.value.id == "os"
        if isinstance(v, ast.Subscript):
            return env(v.value) and isinstance(v.slice, ast.Constant)
        if isinstance(v, ast.Call) and isinstance(v.func, ast.Attribute) and not v.keywords and \
                all(isinstance(a, ast.Constant) for a in v.args) and 1 <= len(v.args) <= 2:
            fn = v.func
            return (fn.attr == "get" and env(fn.value)) or (fn.attr == "getenv" and isinstance(fn.value, ast.Name)
                                                            and fn.value.id == "os")
        return False

    def cell_py(self, f, st, off, add):
        """The channel table for one Python statement in scope: no row, a row, or a STOP."""
        defs, mods, infunc, intry = f.py_ctx[id(st)]
        ln = st.lineno + off  # every statement here is in scope, so a call outside the file is an S row

        def stop(form):
            f.stop(ln, f"Python {form} in scope")
        head = self.py_head(st)
        top = st.value if isinstance(st, ast.Expr) else None  # the statement's own call: its cell below decides it
        if any(isinstance(n, ast.Call) and n is not top and not (isinstance(n.func, ast.Name) and n.func.id in defs)
               and not self.py_plain(n) for e in head for n in ast.walk(e)):
            add("S", ln)  # cell P5 Fi: a call outside the file anywhere in the head (not an environ read) (G wins)
        if any(isinstance(n, ast.NamedExpr) for e in head for n in ast.walk(e)):  # cell P1' (NamedExpr)
            return stop("an assignment expression")
        if isinstance(st, ast.Pass) or (isinstance(st, ast.Expr) and isinstance(st.value, ast.Constant)) or \
                isinstance(st, (ast.If, ast.While, ast.Assert, ast.Try)) or type(st).__name__ == "TryStar":
            return None  # cell P-NOBIND, P3 (the test's G row is added by py_rows)
        if isinstance(st, (ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef)):  # cell P5 B: binds its name only
            # (its body is (d)); a head that runs code at definition time stops
            plain = (ast.Constant, ast.Name, ast.expr_context, ast.arguments, ast.arg, ast.keyword)
            return None if not st.decorator_list and all(isinstance(n, plain) for e in head for n in ast.walk(e)) \
                else stop("a def or class with a decorator or a computed default, annotation, base or keyword")
        if isinstance(st, ast.Match):  # cell P3 (match captures)
            return stop("a match capture") if self.py_binds(st, mods) else None
        if isinstance(st, (ast.With, ast.AsyncWith)):  # cell P3' (`as`); its head's calls: P5 Fi above
            return stop("a With `as` target") if any(i.optional_vars for i in st.items) else None
        if isinstance(st, (ast.For, ast.AsyncFor)):  # cell B / B'
            return None if isinstance(st.target, ast.Name) else stop("a For over a target that is not a Name")
        if isinstance(st, (ast.Assign, ast.AnnAssign)):  # cell P1 / P1' / P1''
            tg = st.targets if isinstance(st, ast.Assign) else [st.target]
            if not all(isinstance(t, ast.Name) for t in tg):
                return stop("an assignment to a target that is not a Name")
            return None if st.value is None or self.py_plain(st.value) else stop("an assignment of a computed value")
        call = st.value if isinstance(st, ast.Expr) and isinstance(st.value, ast.Call) else None
        if call is None:  # cell P1' (AugAssign, global, return ...), C, other statements
            return stop(f"{type(st).__name__}")
        fn = call.func
        owner = fn.value.id if isinstance(fn, ast.Attribute) and isinstance(fn.value, ast.Name) else None
        if (isinstance(fn, ast.Name) and fn.id == "print") or owner == "logging" or owner in self.py_loggers(f):
            filed = any(k.arg == "file" for k in call.keywords) or (owner and re.search(r"FileHandler|filename=",
                                                                                        f.text))  # cell P4
            return add("S", ln) if filed or f.kind != "py" or f.rel in self.captured else None
        args = self.py_exit(st)
        if args is not None:  # cell P5 Cf: X-fail (GH) / X-ok / other exits
            return None if self.py_fail(st, infunc, intry) else stop("sys.exit")
        if isinstance(fn, ast.Attribute) and self.py_root(fn.value) - mods:  # cell P1''' (a receiver)
            return stop("a call on a receiver")
        if isinstance(fn, ast.Name) and fn.id in defs:  # cell P5 B (its body is gated: (d))
            return None
        # cell P5 Fi: a call outside the file (a tainted argument, positional or keyword such as env=, or in a gated
        # region); cell P5 En has no clause of its own: os.environ[..] = v is P1' (STOP), os.putenv,
        # os.environ.update and subprocess env= with a tainted argument are this S row
        return add("S", ln)

    def py_loggers(self, f):
        """Names bound to logging.getLogger(..) in the file (cell P4)."""
        if not hasattr(f, "loggers"):
            f.loggers = {t.id for tree, _ in f.py for n in ast.walk(tree) if isinstance(n, ast.Assign)
                         and isinstance(n.value, ast.Call) and isinstance(n.value.func, ast.Attribute)
                         and n.value.func.attr == "getLogger" for t in n.targets if isinstance(t, ast.Name)}
        return f.loggers

    # rows
    def rows(self):
        out = []
        enum = re.compile(r"(?<![\w./])(" + "|".join(sorted(map(re.escape, self.envs))) + r")(?![\w/-])")
        for f in self.files:
            def add(kind, line, f=f):
                out.append((f.rel, line, kind))
            for n, ln in enumerate(f.lines, 1):
                s = ln.strip()
                if s and not s.startswith("#"):
                    if len(set(enum.findall(ln))) >= 2:
                        add("L", n)
                    if f.kind != "text" and PROBE.search(ln):
                        add("P", n)
            for c in f.cmds:
                self.cmd_rows(f, c, add)
                if id(c) in self.sc:
                    self.cell(f, c, add)
            for tree, off in f.py:
                self.py_rows(f, tree, off, add)
            for line, expr in f.yml_if:
                if self.expr_taint(expr):
                    add("G", line)
            for line, val in f.yml_ctl:
                if "matrix." in val or any(self.expr_taint(m) for m in re.findall(r"\$\{\{(.*?)\}\}", val, re.DOTALL)):
                    add("S", line)
        return out

    def cmd_rows(self, f, c, add):
        msg = c.pname in MSG
        if self.g_row(f, c):
            add("G", c.line)
        if c.kind == "for" and c.words and all(w.lit() in self.ident for w in c.words):
            add("L", c.line)
        words = c.words + [a[1] for a in c.assigns] + [r[2] for r in c.redirs] + \
            [Word(r[3]["parts"], r[3]["line"]) for r in c.redirs if r[3]]
        texts = ([c.text] if c.kind == "arith" else []) + c.arith
        for w in words:
            if not msg:
                for v in vparts(w.parts):
                    self.cur_func = c.func
                    if v[2] in XOPS and self.tname(f, v[1]) == "D":
                        add("X", v[3])
            for p in subparts(w.parts):
                if p[0] == "A":
                    texts.append(p[1])
                    if not msg and self.arith_reads(f, p[1], c.func):
                        add("X", p[2])
        for name, val in c.assigns:
            if name.upper() in self.ukeys and any(v[2] in XOPS for v in vparts(val.parts)):
                add("X", c.line)
        if (c.kind == "arith" and self.arith_reads(f, c.text, c.func)) or \
                any(self.arith_reads(f, t, c.func) for t in c.arith):
            add("X", c.line)
        for t in texts:  # (9)
            for n in re.findall(r"(?<![\w$])([A-Za-z_]\w*)", t):
                if n in self.ident_assigned:
                    f.stop(c.line, f"arithmetic name {n} holds a name")

    def result(self, data):
        found = self.rows()
        irows = {(rel, t) for k, _, rel, t in data if k == "I"}
        stops = []
        byrel = {f.rel: f for f in self.files}
        for f in self.files:
            forms = [(c.line, (f"{x} in a variant-dependent statement is not a form this scan follows: write it "
                               "simpler (see FORMS in tests/variant-gates.py)"))
                     for c in f.cmds if id(c) in self.sc for x in self.formcheck(c)]  # after the closure
            for line, form in f.stops + forms:
                if (f.rel, f.stmt(line)) in irows:
                    found.append((f.rel, line, "I"))
                else:
                    stops.append(f"STOP {f.rel}:{line}: {form}")
        best = {}
        for rel, n, k in found:  # R4: one row per statement, at its first line
            key = (rel, byrel[rel].span(n)[0])
            if key not in best or "IGLXSP".index(k) < "IGLXSP".index(best[key]):
                best[key] = k
        rows = [(k, rel, n, byrel[rel].stmt(n)) for (rel, n), k in best.items()]
        return sorted(rows, key=lambda r: (r[1], r[2])), sorted(set(stops))


def scalars(node):
    if isinstance(node, yaml.ScalarNode):
        yield node
    elif isinstance(node, (yaml.SequenceNode, yaml.MappingNode)):
        for n in node.value:
            yield from scalars(n[1] if isinstance(n, tuple) else n)


def variant_envs(root) -> dict:
    """{variant name: its env's {key: value}} for config/<variant>.env (the env files that set VARIANT=)."""
    out = {}
    for env in sorted((root / "config").glob("*.env")):
        kv = dict(ln.split("=", 1) for ln in env.read_text().splitlines() if re.match(r"^[A-Z_][A-Z0-9_]*=", ln))
        if "VARIANT" in kv:
            out[kv["VARIANT"]] = kv
    return out


def files(root) -> list:
    out = []
    for top in SCAN:
        for p in sorted((root / top).rglob("*")):
            if p.is_file() and b"\0" not in p.read_bytes()[:4096]:
                out.append(p)
    return out


def load_list(root):
    out = []
    for ln in (root / LIST).read_text().splitlines():
        if ln and not ln.startswith("#"):
            row = ln.split("|", 3)
            if len(row) != 4 or row[0] not in ("G", "L", "X", "S", "I") or not row[1].strip():
                raise Fatal(f"{LIST}: not a `KIND|holder|file|text` row with a holder: {ln}")
            out.append(tuple(row))
    return out


def check(root, quiet=False):
    """0 = the tree matches the list, 1 = it does not, 2 = a stop or a parse failure."""
    say = (lambda *a: None) if quiet else print
    try:
        data = load_list(root)
        rows, stops = Scan(root).result(data)
    except Fatal as e:
        say(f"FATAL {e}")
        return 2
    say("== variant/platform decisions (generated) = the reviewed list (tests/data/variant-gates.txt) ==")
    if stops:
        for s in stops:
            say(f"  {s}")
        say("  FAIL: a form the scan does not follow (change the code, or review the line as an I row)")
        return 2
    tree = Counter((k, rel, t) for k, rel, _, t in rows if k != "P")
    listed = Counter((k, rel, t) for k, _, rel, t in data)
    copied = sorted(r for r, n in Counter(data).items() if n > 1 and not r[1].startswith("each: "))
    gaps = [r for r in data if r[1].removeprefix("each: ").startswith("OPEN:")]
    if tree == listed and not copied and len(gaps) == OPEN_ROWS:
        say(f"  ok: {sum(tree.values())} rows, each reviewed")
        return 0
    if len(gaps) != OPEN_ROWS:
        say(f"  FAIL: {len(gaps)} rows are OPEN, OPEN_ROWS is {OPEN_ROWS} (hold a new gap; lower OPEN_ROWS for a closed one):")
        for k, h, rel, t in gaps:
            say(f"    = {k}|{h}|{rel}|{t}")
    if copied:
        say("  FAIL: equal rows share one holder (give each its own, or start it with `each: ` if true for every one):")
        for k, h, rel, t in copied:
            say(f"    = {k}|{h}|{rel}|{t}")
    if tree != listed:
        say("  FAIL: the tree's rows differ from the reviewed list (< tree only, > list only):")
        for k, rel, t in sorted((tree - listed).elements()):
            say(f"    < {k}|{rel}|{t}")
        for k, rel, t in sorted((listed - tree).elements()):
            say(f"    > {k}|{rel}|{t}")
    return 1


def py_bodies_guard():
    """py_head's CLOSING RULE guard: every statement list of every Python statement class (read from its ASDL
    signature: stmt*, excepthandler*, match_case*) is in PY_BODIES, and the read found the known lists (If.body,
    Try.handlers, Try.finalbody, Match.cases); returns a line for each that fails."""
    found = {(c.__name__, n) for c in ast.stmt.__subclasses__()
             for n in re.findall(r"(?:stmt|excepthandler|match_case)\* (\w+)", c.__doc__ or "")}
    known = {("If", "body"), ("Try", "handlers"), ("Try", "finalbody"), ("Match", "cases")}
    return ([f"the ASDL signatures did not give the statement list {c}.{n}" for c, n in sorted(known - found)]
            + [f"the Python statement list {c}.{n} is not in PY_BODIES (py_head would read it as a head)"
               for c, n in sorted(found) if n not in PY_BODIES])


def self_test(root):
    """Each line `expect|file|op|text` of the mutant list on a fresh copy (op + appends a line, ~ replaces
    `old => new` once, - deletes a line; \\n = newline, except in a row of the list), with the `&|file|op|text` lines
    after it applied to the same copy; expect 0 green, 1 a row differs, 2 a stop. First py_bodies_guard()."""
    bad, cases = 0, [None]
    for x in py_bodies_guard():
        bad += 1
        print(f"  GUARD: {x}")
    for ln in (root / MUTANTS).read_text().splitlines():
        if ln.startswith("&|"):
            if not cases[-1]:
                raise Fatal(f"{MUTANTS}: an `&|` line with no mutant before it: {ln}")
            cases[-1].append(ln[2:])
        elif ln and not ln.startswith("#"):
            cases.append([ln])
    with tempfile.TemporaryDirectory(prefix="variant-gates-") as tmp:
        for case in cases:
            d = pathlib.Path(tmp) / "t"
            shutil.rmtree(d, ignore_errors=True)
            for top in SCAN + ("config",):
                shutil.copytree(root / top, d / top)
            (d / "tests/data").mkdir(parents=True)
            shutil.copy(root / LIST, d / LIST)
            want, ok, name = 0, True, " &| ".join(case) if case else "the unchanged copy"
            for k, ln in enumerate(case or []):
                if k == 0:
                    want, ln = ln.split("|", 1)
                    want = int(want)
                rel, op, text = ln.split("|", 2)
                text, p = text if rel == LIST else text.replace("\\n", "\n"), d / rel  # a list row holds no newline
                s = p.read_text()
                if op == "+":
                    s += ("" if s.endswith("\n") else "\n") + text + "\n"
                elif op == "~" and s.count(text.split(" => ", 1)[0]) == 1:
                    s = s.replace(*text.split(" => ", 1))
                elif op == "-" and [x.strip() for x in s.split("\n")].count(text.strip()) == 1:
                    s = "\n".join(x for x in s.split("\n") if x.strip() != text.strip())
                else:
                    print(f"  SETUP: {ln}")
                    ok = False
                    break
                p.write_text(s)
            if not ok:
                bad += 1
                continue
            got = check(d, quiet=True)
            if got != want:
                bad += 1
                print(f"  WRONG want={want} got={got}: {name}")
    print(f"== variant-gates self-test: {len(cases)} cases, {bad} wrong ==")
    return 1 if bad else 0


def main() -> int:
    if sys.argv[1:] == ["--print"]:
        try:
            try:
                data = load_list(HERE)
            except Fatal:
                data = []
            rows, stops = Scan(HERE).result(data)
        except Fatal as e:
            print(f"FATAL {e}")
            return 2
        for k, rel, line, t in rows:
            print(f"{k}|{rel}:{line}|{t}")
        for s in stops:
            print(s)
        return 2 if stops else 0
    if sys.argv[1:] == ["--self-test"]:
        return self_test(HERE)
    return check(HERE)


if __name__ == "__main__":
    sys.exit(main())
