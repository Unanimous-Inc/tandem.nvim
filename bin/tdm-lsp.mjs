#!/usr/bin/env node
// tdm-lsp: a small language server for Tandem.
//
// It is not a second parser. Every diagnostic comes from the compiler that
// already knows the answer:
//
//   tandem check <file>   ->  path:line:col: message           (exit 1 on error)
//   tandem lint  <file>   ->  path:line:col: warning: msg [code] (exit 0)
//
// and every edit comes from the canonical printer:
//
//   tandem fmt <file>      (rewrites in place; the buffer text goes to a
//                           scratch file first, so nothing of his is touched)
//
// The two commands this was written to sit on -- `tandem fmt` reading stdin and
// printing stdout, and `tandem check --json` printing structured diagnostics --
// do not exist yet in compiler/main.c. When they land, publish() below can call
// the JSON form directly and the regular expressions can go; the shapes it
// expects are named in the README.
//
// Diagnostics are computed from the file on disk, so they refresh on open and
// on save. That is deliberate: `tandem check` resolves imports relative to the
// file's own directory, so checking a byte-identical copy elsewhere would
// report missing modules the file does not have.

import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const DIAGNOSTIC_LINE =
  /^(?<file>.*?):(?<line>\d+):(?<col>\d+): (?:(?<severity>warning): )?(?<message>.*?)(?: \[(?<code>[^\]]+)\])?$/;

// The lint warning for a binding nothing reads: `'name' is never used`.
const UNUSED_BINDING = /^'([^']+)' is never used$/;

// The parser reports a missing semicolon at the token after it:
// `Expected ';' after let declaration but found 'println'`.
const MISSING_SEMICOLON = /^Expected ';'/;

function positionAtOrAfter(a, b) {
  return a.line > b.line || (a.line === b.line && a.character >= b.character);
}

function rangesIntersect(a, b) {
  if (!a || !b) return true;
  return positionAtOrAfter(a.end, b.start) && positionAtOrAfter(b.end, a.start);
}

function filePath(uri) {
  if (typeof uri !== 'string' || !uri.startsWith('file:')) return null;
  try {
    return fileURLToPath(uri);
  } catch {
    return null;
  }
}

// Directories a workspace symbol walk does not enter.
const SKIP_DIRECTORIES = new Set(['node_modules', '.git', 'target', 'dist', '.venv', 'vendor']);
const MAX_WORKSPACE_FILES = 2000;

function collectTandemFiles(directory, files) {
  let entries;
  try {
    entries = fs.readdirSync(directory, { withFileTypes: true });
  } catch {
    return;
  }
  entries.sort((a, b) => a.name.localeCompare(b.name));
  for (const entry of entries) {
    if (files.length >= MAX_WORKSPACE_FILES) return;
    const full = path.join(directory, entry.name);
    if (entry.isDirectory()) {
      if (SKIP_DIRECTORIES.has(entry.name)) continue;
      collectTandemFiles(full, files);
    } else if (entry.isFile() && entry.name.endsWith('.tdm')) {
      files.push(full);
    }
  }
}

function isExecutableFile(file) {
  try {
    if (!fs.statSync(file).isFile()) return false;
    fs.accessSync(file, fs.constants.X_OK);
    return true;
  } catch {
    return false;
  }
}

function resolveTandem() {
  if (process.env.TANDEM_BIN) return process.env.TANDEM_BIN;
  const found = spawnSync('sh', ['-c', 'command -v tandem'], { encoding: 'utf8' });
  if (found.status === 0 && found.stdout.trim()) return found.stdout.trim();
  const home = os.homedir();
  const candidates = [
    path.join(home, 'projects/tandem/bin/tandem'),
    path.join(home, 'Projects/tandem/bin/tandem'),
    path.join(home, '.capy/projects/tandem/tandem/bin/tandem'),
    path.join(home, 'tandem/bin/tandem'),
  ];
  for (const candidate of candidates) {
    if (isExecutableFile(candidate)) return candidate;
  }
  return 'tandem';
}

const TANDEM = resolveTandem();

function run(args, cwd) {
  const result = spawnSync(TANDEM, args, { cwd, encoding: 'utf8', timeout: 30000 });
  if (result.error) return { status: null, stdout: '', stderr: String(result.error) };
  return { status: result.status, stdout: result.stdout || '', stderr: result.stderr || '' };
}

// `tandem lint` prints the compiler's own errors too before its warnings, so
// the lint pass keeps only lines it marked as warnings and the check pass
// keeps only the errors; otherwise every type error is published twice.
function parseDiagnostics(output, severity, onlyWarnings = false) {
  const diagnostics = [];
  for (const raw of output.split('\n')) {
    const line = raw.trimEnd();
    if (!line) continue;
    const match = DIAGNOSTIC_LINE.exec(line);
    if (!match || !match.groups) continue;
    const groups = match.groups;
    const isWarning = groups.severity === 'warning';
    if (onlyWarnings && !isWarning) continue;
    diagnostics.push({
      range: {
        start: { line: Math.max(0, Number(groups.line) - 1), character: Math.max(0, Number(groups.col) - 1) },
        end: { line: Math.max(0, Number(groups.line) - 1), character: Math.max(0, Number(groups.col) - 1) + 1 },
      },
      severity: isWarning ? 2 : severity,
      source: 'tandem',
      code: groups.code || (isWarning ? 'lint' : 'error'),
      message: groups.message,
    });
  }
  return diagnostics;
}

const IDENTIFIER_START = /[A-Za-z_$]/;
const IDENTIFIER_PART = /[A-Za-z0-9_$]/;

// Splits a Tandem source into identifiers, string literals and single-character
// punctuation, skipping comments. Hover and definition only need to know where
// names are, not the full grammar.
function tokenize(text) {
  const tokens = [];
  let i = 0;
  let line = 0;
  let character = 0;
  const n = text.length;
  const advance = (count) => {
    for (let k = 0; k < count && i < n; k++) {
      if (text[i] === '\n') {
        line++;
        character = 0;
      } else {
        character++;
      }
      i++;
    }
  };
  while (i < n) {
    const ch = text[i];
    if (ch === '/' && text[i + 1] === '/') {
      while (i < n && text[i] !== '\n') advance(1);
      continue;
    }
    if (ch === '/' && text[i + 1] === '*') {
      advance(2);
      while (i < n && !(text[i] === '*' && text[i + 1] === '/')) advance(1);
      if (i < n) advance(2);
      continue;
    }
    if (ch === '"' || ch === "'" || ch === '`') {
      const quote = ch;
      const startLine = line;
      const startCharacter = character;
      advance(1);
      let value = '';
      while (i < n && text[i] !== quote) {
        if (text[i] === '\\' && i + 1 < n) {
          value += text[i + 1];
          advance(2);
          continue;
        }
        value += text[i];
        advance(1);
      }
      if (i < n) advance(1);
      tokens.push({
        type: 'string',
        text: value,
        line: startLine,
        character: startCharacter,
        endLine: line,
        endCharacter: character,
      });
      continue;
    }
    if (IDENTIFIER_START.test(ch)) {
      const startLine = line;
      const startCharacter = character;
      let value = '';
      while (i < n && IDENTIFIER_PART.test(text[i])) {
        value += text[i];
        advance(1);
      }
      tokens.push({
        type: 'identifier',
        text: value,
        line: startLine,
        character: startCharacter,
        endLine: line,
        endCharacter: character,
      });
      continue;
    }
    if (!/\s/.test(ch)) {
      tokens.push({
        type: 'punct',
        text: ch,
        line,
        character,
        endLine: line,
        endCharacter: character + 1,
      });
    }
    advance(1);
  }
  return tokens;
}

function lineStarts(text) {
  const starts = [0];
  for (let i = 0; i < text.length; i++) {
    if (text[i] === '\n') starts.push(i + 1);
  }
  return starts;
}

function offsetAt(starts, line, character) {
  const start = starts[Math.min(line, starts.length - 1)] ?? 0;
  return start + character;
}

function lineEndOffset(text, starts, line) {
  const next = starts[line + 1];
  return next === undefined ? text.length : next - 1;
}

function sliceBetween(text, starts, from, to) {
  return text.slice(
    offsetAt(starts, from.line, from.character),
    offsetAt(starts, to.line, to.character)
  );
}

// The declaration text from the keyword to the first stop token at depth 0:
// `fn area(r: number): number` for a function, `class Vec` for a class.
function declarationText(text, starts, tokens, startIndex, stops) {
  const start = tokens[startIndex];
  let depth = 0;
  for (let j = startIndex; j < tokens.length; j++) {
    const t = tokens[j];
    if (j > startIndex && depth === 0 && t.type === 'punct' && stops.includes(t.text)) {
      return sliceBetween(text, starts, start, t).trim();
    }
    if (t.type === 'punct') {
      if (t.text === '(' || t.text === '[' || t.text === '{') depth++;
      else if (t.text === ')' || t.text === ']' || t.text === '}') depth = Math.max(0, depth - 1);
    }
    if (j > startIndex && t.line > start.line + 20) break;
  }
  return sliceBetween(text, starts, start, tokens[tokens.length - 1]).trim();
}

// The `{ ... }` body of a function declaration, as token indices.
function functionRange(tokens, nameIndex) {
  let depth = 0;
  let open = -1;
  for (let j = nameIndex + 1; j < tokens.length; j++) {
    const t = tokens[j];
    if (t.type !== 'punct') continue;
    if (t.text === '(' || t.text === '[') depth++;
    else if (t.text === ')' || t.text === ']') depth = Math.max(0, depth - 1);
    else if (t.text === '{' && depth === 0) {
      open = j;
      break;
    }
  }
  if (open === -1) return null;
  let braces = 0;
  for (let k = open; k < tokens.length; k++) {
    const t = tokens[k];
    if (t.type !== 'punct') continue;
    if (t.text === '{') braces++;
    else if (t.text === '}') {
      braces--;
      if (braces === 0) return { start: open, end: k };
    }
  }
  return null;
}

function isParameterName(tokens, index, end) {
  const next = tokens[index + 1];
  if (!next || next.type !== 'punct') return false;
  if (next.text === ':') return true;
  const after = tokens[index + 2];
  return next.text === '?' && after !== undefined && after.type === 'punct' && after.text === ':';
}

// `name: type` pairs in a function's parameter list.
function collectParameters(text, starts, tokens, nameIndex, bodyEnd) {
  let j = nameIndex + 1;
  if (tokens[j] && tokens[j].type === 'punct' && tokens[j].text === '<') {
    let depth = 0;
    for (; j < bodyEnd; j++) {
      if (tokens[j].type !== 'punct') continue;
      if (tokens[j].text === '<') depth++;
      else if (tokens[j].text === '>') {
        depth--;
        if (depth === 0) {
          j++;
          break;
        }
      }
    }
  }
  if (!tokens[j] || tokens[j].type !== 'punct' || tokens[j].text !== '(') return [];
  const open = j;
  let depth = 0;
  let end = open;
  for (; end < bodyEnd; end++) {
    const t = tokens[end];
    if (t.type !== 'punct') continue;
    if (t.text === '(') depth++;
    else if (t.text === ')') {
      depth--;
      if (depth === 0) break;
    }
  }
  const parameters = [];
  let k = open + 1;
  while (k < end) {
    if (tokens[k].type === 'identifier' && isParameterName(tokens, k, end)) {
      const nameToken = tokens[k];
      let typeStart = k + 1;
      while (
        typeStart < end &&
        tokens[typeStart].type === 'punct' &&
        (tokens[typeStart].text === '?' || tokens[typeStart].text === ':')
      ) {
        typeStart++;
      }
      let m = typeStart;
      let d = 0;
      for (; m < end; m++) {
        const t = tokens[m];
        if (t.type !== 'punct') continue;
        if (t.text === '(' || t.text === '[' || t.text === '{' || t.text === '<') d++;
        else if (t.text === ')' || t.text === ']' || t.text === '}' || t.text === '>') d = Math.max(0, d - 1);
        if (d === 0 && t.text === ',') break;
      }
      const last = tokens[Math.max(typeStart, m - 1)];
      parameters.push({
        name: nameToken.text,
        token: nameToken,
        signature: sliceBetween(text, starts, nameToken, {
          line: last.endLine,
          character: last.endCharacter,
        }).trim(),
      });
      k = m + 1;
      continue;
    }
    k++;
  }
  return parameters;
}

// The bindings an `import` statement introduces: named, namespace and default.
function collectImport(tokens, i, imports) {
  const first = tokens[i + 1];
  if (!first) return;
  let source = null;
  let sourceToken = null;
  let end = i + 1;
  for (; end < tokens.length; end++) {
    const t = tokens[end];
    if (t.type === 'string') {
      source = t.text;
      sourceToken = t;
    }
    if (t.type === 'punct' && t.text === ';') break;
    if (t.line > tokens[i].line + 5) break;
  }
  if (!source) return;
  if (first.type === 'punct' && first.text === '{') {
    let k = i + 2;
    while (k < end && !(tokens[k].type === 'punct' && tokens[k].text === '}')) {
      if (tokens[k].type === 'identifier') {
        const importedName = tokens[k].text;
        let local = importedName;
        let localToken = tokens[k];
        if (
          tokens[k + 1] &&
          tokens[k + 1].type === 'identifier' &&
          tokens[k + 1].text === 'as' &&
          tokens[k + 2] &&
          tokens[k + 2].type === 'identifier'
        ) {
          local = tokens[k + 2].text;
          localToken = tokens[k + 2];
          k += 2;
        }
        imports.set(local, { importedName, source, sourceToken, token: localToken, kind: 'named' });
      }
      k++;
    }
    return;
  }
  if (first.type === 'punct' && first.text === '*') {
    if (
      tokens[i + 2] &&
      tokens[i + 2].type === 'identifier' &&
      tokens[i + 2].text === 'as' &&
      tokens[i + 3] &&
      tokens[i + 3].type === 'identifier'
    ) {
      imports.set(tokens[i + 3].text, {
        importedName: '*',
        source,
        sourceToken,
        token: tokens[i + 3],
        kind: 'namespace',
      });
    }
    return;
  }
  if (first.type === 'identifier') {
    imports.set(first.text, {
      importedName: 'default',
      source,
      sourceToken,
      token: first,
      kind: 'default',
    });
  }
}

function analyzeDocument(text) {
  const tokens = tokenize(text);
  const starts = lineStarts(text);
  const functions = [];
  for (let i = 0; i < tokens.length; i++) {
    const token = tokens[i];
    if (token.type !== 'identifier' || token.text !== 'fn') continue;
    let nameIndex = i + 1;
    if (tokens[nameIndex] && tokens[nameIndex].type === 'punct' && tokens[nameIndex].text === '*') nameIndex++;
    const nameToken = tokens[nameIndex];
    if (!nameToken || nameToken.type !== 'identifier') continue;
    const body = functionRange(tokens, nameIndex);
    if (!body) continue;
    functions.push({
      start: i,
      end: body.end,
      startLine: token.line,
      endLine: tokens[body.end].line,
      nameIndex,
    });
  }
  const scopeFor = (index) => {
    let best = null;
    for (const fn of functions) {
      if (index >= fn.start && index <= fn.end && (!best || fn.start >= best.start)) best = fn;
    }
    return best ? { start: best.start, end: best.end } : null;
  };
  const declarations = [];
  const imports = new Map();
  const add = (name, kind, token, signature, scope = null) => {
    declarations.push({ name, kind, token, signature, scope });
  };
  for (let i = 0; i < tokens.length; i++) {
    const token = tokens[i];
    if (token.type !== 'identifier') continue;
    const next = tokens[i + 1];
    if (!next) continue;
    if (token.text === 'fn') {
      if (tokens[i - 1] && tokens[i - 1].type === 'identifier' && tokens[i - 1].text === 'extern') continue;
      let nameIndex = i + 1;
      if (tokens[nameIndex] && tokens[nameIndex].type === 'punct' && tokens[nameIndex].text === '*') nameIndex++;
      const nameToken = tokens[nameIndex];
      if (!nameToken || nameToken.type !== 'identifier') continue;
      const signature = declarationText(text, starts, tokens, i, ['{', ';']);
      add(nameToken.text, 'function', nameToken, signature);
      const fn = functions.find((f) => f.start === i);
      if (fn) {
        const scope = { start: fn.start, end: fn.end };
        for (const param of collectParameters(text, starts, tokens, nameIndex, fn.end)) {
          add(param.name, 'parameter', param.token, param.signature, scope);
        }
      }
      continue;
    }
    if (token.text === 'class' || token.text === 'interface' || token.text === 'enum') {
      if (next.type !== 'identifier') continue;
      add(next.text, token.text, next, declarationText(text, starts, tokens, i, ['{']));
      continue;
    }
    if (token.text === 'type') {
      if (next.type !== 'identifier') continue;
      add(next.text, 'type', next, declarationText(text, starts, tokens, i, [';']));
      continue;
    }
    if (token.text === 'let' || token.text === 'const') {
      if (next.type !== 'identifier') continue;
      const signature = text
        .slice(offsetAt(starts, token.line, token.character), lineEndOffset(text, starts, token.line))
        .trim();
      add(next.text, token.text, next, signature, scopeFor(i));
      continue;
    }
    if (token.text === 'extern') {
      let j = i + 1;
      while (
        j < tokens.length &&
        !(tokens[j].type === 'identifier' && tokens[j].text === 'fn') &&
        tokens[j].line <= token.line + 1
      ) {
        j++;
      }
      const fnToken = tokens[j];
      const nameToken = tokens[j + 1];
      if (fnToken && fnToken.text === 'fn' && nameToken && nameToken.type === 'identifier') {
        add(nameToken.text, 'extern', nameToken, declarationText(text, starts, tokens, i, [';']));
      }
      continue;
    }
    if (token.text === 'import') {
      collectImport(tokens, i, imports);
    }
  }
  return { tokens, starts, declarations, imports, functions };
}

function tokenAtPosition(tokens, position) {
  for (const token of tokens) {
    if (token.line > position.line) break;
    if (token.line === position.line && position.character >= token.character && position.character < token.endCharacter) {
      return token;
    }
  }
  return null;
}

function enclosingFunctions(functions, index) {
  return functions
    .filter((fn) => index >= fn.start && index <= fn.end)
    .sort((a, b) => b.start - a.start);
}

function findDeclaration(analysis, token) {
  const { declarations, functions, tokens } = analysis;
  const index = tokens.indexOf(token);
  for (const fn of enclosingFunctions(functions, index)) {
    const scoped = declarations.find(
      (d) => d.name === token.text && d.scope && d.scope.start === fn.start && d.scope.end === fn.end
    );
    if (scoped) return scoped;
  }
  return declarations.find((d) => d.name === token.text && d.scope === null) || null;
}

// A call site: an identifier followed by `(`, and not the name a declaration
// gives itself (`fn name(...)`).
function isCallSite(tokens, index) {
  const token = tokens[index];
  if (!token || token.type !== 'identifier') return false;
  const next = tokens[index + 1];
  if (!next || next.type !== 'punct' || next.text !== '(') return false;
  const previous = tokens[index - 1];
  if (previous && previous.type === 'identifier' && (previous.text === 'fn' || previous.text === 'extern')) {
    return false;
  }
  if (
    previous &&
    previous.type === 'punct' &&
    previous.text === '*' &&
    tokens[index - 2] &&
    tokens[index - 2].type === 'identifier' &&
    tokens[index - 2].text === 'fn'
  ) {
    return false;
  }
  return true;
}

// The CallHierarchyItem for a declaration: the whole function for a function,
// the name alone for anything without a body, and the name as the selection.
function callItem(uri, analysis, declaration) {
  const tokens = analysis.tokens;
  const index = tokens.indexOf(declaration.token);
  let range = tokenRange(declaration.token);
  if (declaration.kind === 'function') {
    const fn = analysis.functions.find((f) => f.nameIndex === index);
    if (fn && tokens[fn.start] && tokens[fn.end]) {
      const start = tokens[fn.start];
      const end = tokens[fn.end];
      range = {
        start: { line: start.line, character: start.character },
        end: { line: end.endLine, character: end.endCharacter },
      };
    }
  }
  return {
    name: declaration.name,
    kind: declaration.kind === 'class' || declaration.kind === 'interface' || declaration.kind === 'enum' ? 5 : 12,
    uri,
    range,
    selectionRange: tokenRange(declaration.token),
  };
}

function callKey(item) {
  return `${item.uri}:${item.name}:${item.selectionRange.start.line}:${item.selectionRange.start.character}`;
}

// The names in a type's `extends` or `implements` clause, up to the body. A
// qualified name (`ns.Shape`) is recorded by its last segment.
function typeClauseNames(analysis, declaration, keyword) {
  const tokens = analysis.tokens;
  const index = tokens.indexOf(declaration.token);
  if (index === -1) return [];
  const names = [];
  let inClause = false;
  for (let cursor = index + 1; cursor < tokens.length; cursor++) {
    const token = tokens[cursor];
    if (token.type === 'punct' && token.text === '{') break;
    if (token.type !== 'identifier') continue;
    if (token.text === 'extends' || token.text === 'implements') {
      inClause = token.text === keyword;
      continue;
    }
    if (!inClause) continue;
    if (!names.includes(token.text)) names.push(token.text);
  }
  return names;
}

// The TypeHierarchyItem for a class, interface or enum: the whole declaration
// as the range, the name as the selection.
function typeItem(uri, analysis, declaration) {
  const tokens = analysis.tokens;
  const nameIndex = tokens.indexOf(declaration.token);
  const keyword = nameIndex > 0 ? tokens[nameIndex - 1] : null;
  const body = typeBodyRange(analysis, declaration);
  const start = keyword && keyword.type === 'identifier' ? keyword : declaration.token;
  const end = body ? tokens[body.close] : declaration.token;
  const kind = declaration.kind === 'interface' ? 11 : declaration.kind === 'enum' ? 10 : 5;
  return {
    name: declaration.name,
    kind,
    uri,
    range: {
      start: { line: start.line, character: start.character },
      end: { line: end.endLine, character: end.endCharacter },
    },
    selectionRange: tokenRange(declaration.token),
  };
}

function findDefaultExport(analysis) {
  const { tokens, declarations } = analysis;
  for (let i = 0; i < tokens.length - 1; i++) {
    if (
      tokens[i].type === 'identifier' &&
      tokens[i].text === 'export' &&
      tokens[i + 1].type === 'identifier' &&
      tokens[i + 1].text === 'default'
    ) {
      let j = i + 2;
      if (tokens[j] && tokens[j].type === 'identifier' && tokens[j].text === 'async') j++;
      if (
        tokens[j] &&
        tokens[j].type === 'identifier' &&
        (tokens[j].text === 'fn' || tokens[j].text === 'class' || tokens[j].text === 'interface')
      ) {
        let k = j + 1;
        if (tokens[k] && tokens[k].type === 'punct' && tokens[k].text === '*') k++;
        const nameToken = tokens[k];
        if (nameToken && nameToken.type === 'identifier') {
          const found = declarations.find((d) => d.kind !== 'parameter' && d.token === nameToken);
          if (found) return found;
        }
      }
    }
  }
  return null;
}

// The declarations an `export` makes importable by name.
function exportedDeclarations(analysis) {
  const { tokens, declarations } = analysis;
  const exported = [];
  const seen = new Set();
  for (let i = 0; i < tokens.length; i++) {
    const token = tokens[i];
    if (token.type !== 'identifier' || token.text !== 'export') continue;
    let j = i + 1;
    if (tokens[j] && tokens[j].type === 'identifier' && tokens[j].text === 'default') continue;
    if (tokens[j] && tokens[j].type === 'identifier' && tokens[j].text === 'async') j++;
    const keyword = tokens[j];
    if (
      !keyword ||
      keyword.type !== 'identifier' ||
      !['fn', 'class', 'interface', 'enum', 'type', 'let', 'const', 'extern'].includes(
        keyword.text
      )
    ) {
      continue;
    }
    const nameToken = tokens[j + 1];
    if (!nameToken || nameToken.type !== 'identifier') continue;
    const found = declarations.find(
      (d) => d.kind !== 'parameter' && d.token === nameToken
    );
    if (!found || seen.has(found.name)) continue;
    seen.add(found.name);
    exported.push(found);
  }
  return exported;
}

function resolveImport(fromFile, source) {
  if (typeof source !== 'string' || !source.startsWith('.')) return null;
  const base = path.resolve(path.dirname(fromFile), source);
  for (const candidate of [base, base + '.tdm', path.join(base, 'index.tdm')]) {
    try {
      if (fs.statSync(candidate).isFile()) return candidate;
    } catch {
      /* keep looking */
    }
  }
  return null;
}

// The import source string that names `toFile` from `fromFile`: relative to
// the importing file, in the style the original used — no `.tdm` when it had
// none, and the directory itself when the old target was an index.
function relativeImportSource(fromFile, toFile, original) {
  let rel = path.relative(path.dirname(fromFile), toFile).split(path.sep).join('/');
  if (!rel.startsWith('.')) rel = './' + rel;
  if (rel.endsWith('/index.tdm') && !original.endsWith('/index.tdm')) {
    rel = rel.slice(0, -'/index.tdm'.length);
    if (rel === '' || rel === '.') rel = '.';
  } else if (rel.endsWith('.tdm') && !original.endsWith('.tdm')) {
    rel = rel.slice(0, -4);
  }
  return rel;
}

function sameSymbol(a, b) {
  return (
    a &&
    b &&
    a.uri === b.uri &&
    a.name === b.name &&
    a.token.line === b.token.line &&
    a.token.character === b.token.character
  );
}

function tokenRange(token) {
  return {
    start: { line: token.line, character: token.character },
    end: { line: token.endLine, character: token.endCharacter },
  };
}

function lineRange(text, starts, token) {
  const end = lineEndOffset(text, starts, token.line);
  return {
    start: { line: token.line, character: token.character },
    end: { line: token.line, character: end - starts[token.line] },
  };
}

function blockRange(tokens, nameIndex) {
  const body = functionRange(tokens, nameIndex);
  if (!body) return null;
  const open = tokens[body.start];
  const close = tokens[body.end];
  return {
    start: { line: open.line, character: open.character },
    end: { line: close.endLine, character: close.endCharacter },
  };
}

const SYMBOL_KINDS = {
  function: 12,
  extern: 12,
  class: 5,
  interface: 11,
  enum: 10,
  type: 26,
  let: 13,
  const: 14,
  parameter: 13,
};

const COMPLETION_KINDS = {
  function: 3,
  extern: 3,
  class: 7,
  interface: 8,
  enum: 13,
  type: 25,
  let: 6,
  const: 21,
  parameter: 6,
};

const SEMANTIC_TOKEN_TYPES = [
  'namespace',
  'class',
  'enum',
  'interface',
  'type',
  'function',
  'property',
  'parameter',
  'variable',
];

const SEMANTIC_TOKEN_MODIFIERS = ['declaration', 'readonly'];

const SEMANTIC_DECLARATION_KINDS = {
  function: 'function',
  extern: 'function',
  class: 'class',
  interface: 'interface',
  enum: 'enum',
  type: 'type',
  let: 'variable',
  const: 'variable',
  parameter: 'parameter',
};

const KEYWORDS = [
  'abstract',
  'as',
  'async',
  'await',
  'break',
  'case',
  'catch',
  'class',
  'const',
  'continue',
  'default',
  'defer',
  'delete',
  'do',
  'else',
  'enum',
  'export',
  'extends',
  'extern',
  'false',
  'finally',
  'fn',
  'for',
  'from',
  'get',
  'if',
  'implements',
  'import',
  'in',
  'interface',
  'is',
  'kind',
  'let',
  'load',
  'mut',
  'new',
  'null',
  'of',
  'private',
  'protected',
  'public',
  'return',
  'set',
  'static',
  'super',
  'switch',
  'this',
  'throw',
  'true',
  'try',
  'type',
  'unsafe',
  'while',
  'yield',
];

function declarationRange(text, starts, analysis, declaration) {
  const { tokens, functions } = analysis;
  const index = tokens.indexOf(declaration.token);
  if (declaration.kind === 'function') {
    const fn = functions.find((f) => tokens[f.nameIndex] === declaration.token);
    if (fn) {
      return {
        start: { line: tokens[fn.start].line, character: tokens[fn.start].character },
        end: { line: tokens[fn.end].endLine, character: tokens[fn.end].endCharacter },
      };
    }
  }
  if (declaration.kind === 'class' || declaration.kind === 'interface' || declaration.kind === 'enum') {
    const body = blockRange(tokens, index);
    if (body) {
      const keyword = tokens[index - 1] || declaration.token;
      return {
        start: { line: keyword.line, character: keyword.character },
        end: body.end,
      };
    }
  }
  return lineRange(text, starts, declaration.token);
}

function signatureParameters(signature) {
  const open = signature.indexOf('(');
  if (open === -1) return [];
  let depth = 0;
  let close = -1;
  for (let i = open; i < signature.length; i++) {
    const ch = signature[i];
    if (ch === '(' || ch === '[' || ch === '{' || ch === '<') depth++;
    else if (ch === ')' || ch === ']' || ch === '}' || ch === '>') {
      depth--;
      if (depth === 0 && ch === ')') {
        close = i;
        break;
      }
    }
  }
  if (close === -1) return [];
  const inner = signature.slice(open + 1, close).trim();
  if (!inner) return [];
  const parameters = [];
  let start = 0;
  depth = 0;
  for (let i = 0; i <= inner.length; i++) {
    const ch = inner[i];
    if (ch === '(' || ch === '[' || ch === '{' || ch === '<') depth++;
    else if (ch === ')' || ch === ']' || ch === '}' || ch === '>') depth = Math.max(0, depth - 1);
    if ((ch === ',' && depth === 0) || i === inner.length) {
      const label = inner.slice(start, i).trim();
      if (label) parameters.push({ label });
      start = i + 1;
    }
  }
  return parameters;
}

// The type a declaration names: its own name for a type declaration, the
// annotation on a `let`/`const` or parameter, or the `new Type(...)` it is
// built with. `null` when the declaration names no type.
function declaredTypeName(declaration) {
  if (!declaration) return null;
  if (
    declaration.kind === 'class' ||
    declaration.kind === 'interface' ||
    declaration.kind === 'enum'
  ) {
    return declaration.name;
  }
  if (typeof declaration.signature !== 'string') return null;
  const annotated = /:\s*([A-Za-z_$][A-Za-z0-9_$.]*)/.exec(declaration.signature);
  if (annotated) return annotated[1];
  const constructed = /new\s+([A-Za-z_$][A-Za-z0-9_$.]*)/.exec(declaration.signature);
  return constructed ? constructed[1] : null;
}

// The brace range of a class, interface or enum body, in token indexes.
function typeBodyRange(analysis, declaration) {
  const tokens = analysis.tokens;
  const index = tokens.indexOf(declaration.token);
  if (index === -1) return null;
  let open = index;
  while (
    open < tokens.length &&
    !(tokens[open].type === 'punct' && tokens[open].text === '{')
  ) {
    open++;
  }
  if (open >= tokens.length) return null;
  let depth = 0;
  for (let k = open; k < tokens.length; k++) {
    const token = tokens[k];
    if (token.type === 'punct') {
      if (token.text === '{' || token.text === '(' || token.text === '[') depth++;
      else if (token.text === '}' || token.text === ')' || token.text === ']') {
        depth--;
        if (depth === 0) return { open, close: k };
      }
    }
  }
  return null;
}

// The class, interface or enum whose body holds the token at this index.
function enclosingTypeDeclaration(analysis, index) {
  for (const declaration of analysis.declarations) {
    if (
      declaration.kind !== 'class' &&
      declaration.kind !== 'interface' &&
      declaration.kind !== 'enum'
    ) {
      continue;
    }
    const body = typeBodyRange(analysis, declaration);
    if (!body) continue;
    const name = analysis.tokens.indexOf(declaration.token);
    if (index === name || (index > body.open && index < body.close)) {
      return { declaration, body };
    }
  }
  return null;
}

// Whether a class declares `implements` with this interface name before its
// body. A qualified name (`ns.Shape`) matches on its last segment.
function implementsInterface(analysis, declaration, name) {
  const tokens = analysis.tokens;
  const index = tokens.indexOf(declaration.token);
  if (index === -1) return false;
  let cursor = index + 1;
  let sawImplements = false;
  while (
    cursor < tokens.length &&
    !(tokens[cursor].type === 'punct' && tokens[cursor].text === '{')
  ) {
    const token = tokens[cursor];
    if (token.type === 'identifier') {
      if (token.text === 'implements') sawImplements = true;
      else if (sawImplements && token.text === name) return true;
    }
    cursor++;
  }
  return false;
}

// The token of a member declared directly in a type's body.
function memberToken(analysis, declaration, name) {
  const body = typeBodyRange(analysis, declaration);
  if (!body) return null;
  const tokens = analysis.tokens;
  let depth = 0;
  for (let k = body.open; k <= body.close; k++) {
    const token = tokens[k];
    if (token.type === 'punct') {
      if (token.text === '{' || token.text === '(' || token.text === '[') depth++;
      else if (token.text === '}' || token.text === ')' || token.text === ']') {
        depth--;
        continue;
      }
    }
    if (depth !== 1 || token.type !== 'identifier' || token.text !== name) continue;
    const next = tokens[k + 1];
    if (!next || next.type !== 'punct') continue;
    if (next.text === '(' || next.text === '<' || next.text === ':') return token;
    if (next.text === '?' && tokens[k + 2] && tokens[k + 2].text === ':') return token;
    if (next.text === '=') return token;
  }
  return null;
}

// The fields, methods and enum members declared in a type's body.
function typeMembers(analysis, name) {
  const declaration = analysis.declarations.find(
    (d) =>
      d.name === name &&
      (d.kind === 'class' || d.kind === 'interface' || d.kind === 'enum')
  );
  if (!declaration) return null;
  const tokens = analysis.tokens;
  const index = tokens.indexOf(declaration.token);
  if (index === -1) return null;
  let open = index;
  while (
    open < tokens.length &&
    !(tokens[open].type === 'punct' && tokens[open].text === '{')
  ) {
    open++;
  }
  if (open >= tokens.length) return null;
  const members = [];
  let depth = 0;
  for (let k = open; k < tokens.length; k++) {
    const token = tokens[k];
    if (token.type === 'punct') {
      if (token.text === '{' || token.text === '(' || token.text === '[') depth++;
      else if (token.text === '}' || token.text === ')' || token.text === ']') {
        depth--;
        if (depth === 0) break;
        continue;
      }
    }
    if (depth !== 1 || token.type !== 'identifier') continue;
    const next = tokens[k + 1];
    if (!next) continue;
    if (next.type !== 'punct') continue;
    const after = tokens[k + 2];
    if (next.text === ':') members.push({ name: token.text, kind: 'field' });
    else if (
      next.text === '?' &&
      after &&
      after.type === 'punct' &&
      after.text === ':'
    ) {
      members.push({ name: token.text, kind: 'field' });
    } else if (next.text === '(' || next.text === '<') {
      members.push({ name: token.text, kind: 'method' });
    } else if (
      declaration.kind === 'enum' &&
      (next.text === '=' || next.text === ',')
    ) {
      members.push({ name: token.text, kind: 'enum' });
    }
  }
  return { declaration, members };
}

function callAtPosition(analysis, position) {
  const { tokens, starts } = analysis;
  const offset = offsetAt(starts, position.line, position.character);
  const stack = [];
  for (let i = 0; i < tokens.length; i++) {
    const token = tokens[i];
    const tokenStart = offsetAt(starts, token.line, token.character);
    if (tokenStart > offset) break;
    if (token.type !== 'punct') continue;
    if (token.text === ')' && tokenStart === offset) break;
    if (token.text === '(') stack.push(i);
    else if (token.text === ')') stack.pop();
  }
  if (stack.length === 0) return null;
  const openIndex = stack[stack.length - 1];
  const callee = tokens[openIndex - 1];
  if (!callee || callee.type !== 'identifier') return null;
  let depth = 0;
  let commas = 0;
  for (let i = openIndex + 1; i < tokens.length; i++) {
    const token = tokens[i];
    const tokenStart = offsetAt(starts, token.line, token.character);
    if (tokenStart >= offset) break;
    if (token.type !== 'punct') continue;
    if (token.text === '(' || token.text === '[' || token.text === '{') depth++;
    else if (token.text === ')' || token.text === ']' || token.text === '}') {
      if (depth === 0) break;
      depth--;
    } else if (token.text === ',' && depth === 0) {
      commas++;
    }
  }
  return { callee, activeParameter: commas };
}

function positionInRange(position, range) {
  if (!range || !range.start || !range.end) return true;
  const afterStart =
    position.line > range.start.line ||
    (position.line === range.start.line && position.character >= range.start.character);
  const beforeEnd =
    position.line < range.end.line ||
    (position.line === range.end.line && position.character < range.end.character);
  return afterStart && beforeEnd;
}

function callArguments(tokens, openIndex) {
  let depth = 0;
  let closeIndex = -1;
  const args = [];
  let expectingStart = true;
  for (let i = openIndex + 1; i < tokens.length; i++) {
    const token = tokens[i];
    if (token.type === 'punct') {
      if (token.text === '(' || token.text === '[' || token.text === '{') {
        if (expectingStart) {
          args.push(i);
          expectingStart = false;
        }
        depth++;
        continue;
      }
      if (token.text === ')' || token.text === ']' || token.text === '}') {
        if (depth === 0 && token.text === ')') {
          closeIndex = i;
          break;
        }
        depth = Math.max(0, depth - 1);
        continue;
      }
      if (token.text === ',' && depth === 0) {
        expectingStart = true;
        continue;
      }
    }
    if (expectingStart) {
      args.push(i);
      expectingStart = false;
    }
  }
  return { closeIndex, args };
}

class Server {
  constructor() {
    this.documents = new Map(); // uri -> { text, version }
    this.diagnostics = new Map(); // uri -> diagnostics from the last publish
    this.roots = []; // workspace folder uris from initialize
    this.clientWatches = false; // the client accepts dynamic file watchers
    this.nextRequestId = 1;
    this.buffer = Buffer.alloc(0);
    this.shutdownRequested = false;
  }

  listen() {
    process.stdin.on('data', (chunk) => this.onData(chunk));
    process.stdin.on('end', () => process.exit(this.shutdownRequested ? 0 : 1));
  }

  onData(chunk) {
    this.buffer = Buffer.concat([this.buffer, chunk]);
    for (;;) {
      const headerEnd = this.buffer.indexOf('\r\n\r\n');
      if (headerEnd === -1) return;
      const header = this.buffer.subarray(0, headerEnd).toString('utf8');
      const lengthMatch = /Content-Length: (\d+)/i.exec(header);
      if (!lengthMatch) {
        this.buffer = this.buffer.subarray(headerEnd + 4);
        continue;
      }
      const length = Number(lengthMatch[1]);
      const start = headerEnd + 4;
      if (this.buffer.length < start + length) return;
      const body = this.buffer.subarray(start, start + length).toString('utf8');
      this.buffer = this.buffer.subarray(start + length);
      let message;
      try {
        message = JSON.parse(body);
      } catch {
        continue;
      }
      try {
        this.handle(message);
      } catch (error) {
        const id = message && typeof message === 'object' ? message.id : undefined;
        const detail = error instanceof Error ? error.message : String(error);
        if (id !== undefined) {
          this.send({ id, error: { code: -32603, message: detail } });
        } else {
          process.stderr.write(`tdm-lsp: ${detail}\n`);
        }
      }
    }
  }

  send(message) {
    const body = JSON.stringify({ jsonrpc: '2.0', ...message });
    process.stdout.write(`Content-Length: ${Buffer.byteLength(body)}\r\n\r\n${body}`);
  }

  notify(method, params) {
    this.send({ method, params });
  }

  handle(message) {
    const { id, method, params } = message;
    if (typeof method !== 'string') return;
    switch (method) {
      case 'initialize':
        this.roots = [];
        this.clientWatches = !!(
          params &&
          params.capabilities &&
          params.capabilities.workspace &&
          params.capabilities.workspace.didChangeWatchedFiles &&
          params.capabilities.workspace.didChangeWatchedFiles.dynamicRegistration
        );
        if (params && typeof params.rootUri === 'string') this.roots.push(params.rootUri);
        if (params && Array.isArray(params.workspaceFolders)) {
          for (const folder of params.workspaceFolders) {
            if (folder && typeof folder.uri === 'string' && !this.roots.includes(folder.uri)) {
              this.roots.push(folder.uri);
            }
          }
        }
        this.send({
          id,
          result: {
            serverInfo: { name: 'tdm-lsp', version: '0.1.0' },
            capabilities: {
              textDocumentSync: { openClose: true, change: 1, save: { includeText: false } },
              documentFormattingProvider: true,
              codeActionProvider: { codeActionKinds: ['quickfix'] },
              hoverProvider: true,
              definitionProvider: true,
              typeDefinitionProvider: true,
              implementationProvider: true,
              callHierarchyProvider: true,
              typeHierarchyProvider: true,
              referencesProvider: true,
              documentHighlightProvider: true,
              completionProvider: { triggerCharacters: ['.', '/'] },
              documentLinkProvider: { resolveProvider: false },
              renameProvider: { prepareProvider: true },
              documentSymbolProvider: true,
              signatureHelpProvider: { triggerCharacters: ['(', ','] },
              inlayHintProvider: true,
              semanticTokensProvider: {
                legend: {
                  tokenTypes: SEMANTIC_TOKEN_TYPES,
                  tokenModifiers: SEMANTIC_TOKEN_MODIFIERS,
                },
                full: true,
              },
              workspaceSymbolProvider: true,
              workspace: {
                fileOperations: {
                  willRename: { filters: [{ pattern: { glob: '**/*.tdm' } }] },
                },
              },
            },
          },
        });
        return;
      case 'initialized':
        if (this.clientWatches) this.registerFileWatchers();
        return;
      case 'shutdown':
        this.shutdownRequested = true;
        this.send({ id, result: null });
        return;
      case 'exit':
        process.exit(this.shutdownRequested ? 0 : 1);
        return;
      case 'textDocument/didOpen': {
        const document = params.textDocument;
        this.documents.set(document.uri, { text: document.text, version: document.version });
        this.publish(document.uri);
        return;
      }
      case 'textDocument/didChange': {
        const document = params.textDocument;
        const entry = this.documents.get(document.uri) || {};
        // Full sync: the only change event is the whole buffer.
        const change = (params.contentChanges || []).slice(-1)[0];
        this.documents.set(document.uri, {
          text: change && typeof change.text === 'string' ? change.text : entry.text,
          version: document.version,
        });
        return;
      }
      case 'textDocument/didSave':
        this.publish(params.textDocument.uri);
        return;
      case 'workspace/didChangeWatchedFiles': {
        for (const uri of this.documents.keys()) this.publish(uri);
        return;
      }
      case 'textDocument/didClose':
        this.documents.delete(params.textDocument.uri);
        this.notify('textDocument/publishDiagnostics', {
          uri: params.textDocument.uri,
          diagnostics: [],
        });
        return;
      case 'textDocument/formatting': {
        this.send({ id, result: this.format(params.textDocument.uri) });
        return;
      }
      case 'textDocument/codeAction': {
        this.send({ id, result: this.codeActions(params) });
        return;
      }
      case 'textDocument/hover': {
        this.send({ id, result: this.hover(params) });
        return;
      }
      case 'textDocument/definition': {
        this.send({ id, result: this.definition(params) });
        return;
      }
      case 'textDocument/typeDefinition': {
        this.send({ id, result: this.typeDefinition(params) });
        return;
      }
      case 'textDocument/implementation': {
        this.send({ id, result: this.implementations(params) });
        return;
      }
      case 'textDocument/prepareTypeHierarchy': {
        this.send({ id, result: this.prepareTypeHierarchy(params) });
        return;
      }
      case 'typeHierarchy/supertypes': {
        this.send({ id, result: this.supertypes(params) });
        return;
      }
      case 'typeHierarchy/subtypes': {
        this.send({ id, result: this.subtypes(params) });
        return;
      }
      case 'textDocument/prepareCallHierarchy': {
        this.send({ id, result: this.prepareCallHierarchy(params) });
        return;
      }
      case 'callHierarchy/incomingCalls': {
        this.send({ id, result: this.incomingCalls(params) });
        return;
      }
      case 'callHierarchy/outgoingCalls': {
        this.send({ id, result: this.outgoingCalls(params) });
        return;
      }
      case 'textDocument/references': {
        this.send({ id, result: this.references(params) });
        return;
      }
      case 'textDocument/documentHighlight': {
        this.send({ id, result: this.documentHighlights(params) });
        return;
      }
      case 'textDocument/documentLink': {
        this.send({ id, result: this.documentLinks(params) });
        return;
      }
      case 'textDocument/completion': {
        this.send({ id, result: this.completions(params) });
        return;
      }
      case 'textDocument/prepareRename': {
        this.send({ id, result: this.prepareRename(params) });
        return;
      }
      case 'textDocument/rename': {
        this.send({ id, result: this.rename(params) });
        return;
      }
      case 'textDocument/documentSymbol': {
        this.send({ id, result: this.documentSymbols(params) });
        return;
      }
      case 'workspace/symbol': {
        this.send({ id, result: this.workspaceSymbols(params) });
        return;
      }
      case 'textDocument/signatureHelp': {
        this.send({ id, result: this.signatureHelp(params) });
        return;
      }
      case 'workspace/willRenameFiles': {
        this.send({ id, result: this.filesToRename(params) });
        return;
      }
      case 'workspace/didRenameFiles': {
        return;
      }
      case 'textDocument/inlayHint': {
        this.send({ id, result: this.inlayHints(params) });
        return;
      }
      case 'textDocument/semanticTokens/full': {
        this.send({ id, result: this.semanticTokens(params) });
        return;
      }
      default:
        if (id !== undefined) this.send({ id, result: null });
    }
  }

  // Ask the client to watch .tdm files, so a change to an imported file
  // refreshes every open document's diagnostics.
  registerFileWatchers() {
    this.send({
      id: this.nextRequestId++,
      method: 'client/registerCapability',
      params: {
        registrations: [
          {
            id: 'tdm-lsp-watched-files',
            method: 'workspace/didChangeWatchedFiles',
            registerOptions: {
              watchers: [{ globPattern: '**/*.tdm' }],
            },
          },
        ],
      },
    });
  }

  publish(uri) {
    const file = filePath(uri);
    if (!file) return;
    const cwd = path.dirname(file);
    const base = path.basename(file);
    const diagnostics = [];
    const checked = run(['check', base], cwd);
    diagnostics.push(...parseDiagnostics(`${checked.stderr}\n${checked.stdout}`, 1));
    const linted = run(['lint', base], cwd);
    diagnostics.push(...parseDiagnostics(`${linted.stderr}\n${linted.stdout}`, 2, true));
    this.diagnostics.set(uri, diagnostics);
    this.notify('textDocument/publishDiagnostics', { uri, diagnostics });
  }

  // Quick fixes for the diagnostics the client sends with the request, or for
  // the ones published for the document when the client sends none.
  codeActions(params) {
    const uri = params && params.textDocument ? params.textDocument.uri : null;
    const range = params && params.range ? params.range : null;
    const context = params && params.context ? params.context : {};
    const only = Array.isArray(context.only) ? context.only : null;
    if (only && !only.some((kind) => kind === 'quickfix' || kind.startsWith('quickfix.'))) {
      return [];
    }
    const published = this.diagnostics.get(uri) || [];
    const diagnostics =
      Array.isArray(context.diagnostics) && context.diagnostics.length
        ? context.diagnostics
        : published.filter((diagnostic) => rangesIntersect(diagnostic.range, range));
    const actions = [];
    for (const diagnostic of diagnostics) {
      const action = this.quickFix(uri, diagnostic);
      if (action) actions.push(action);
    }
    return actions;
  }

  quickFix(uri, diagnostic) {
    const message = diagnostic && typeof diagnostic.message === 'string' ? diagnostic.message : '';
    const start = diagnostic && diagnostic.range ? diagnostic.range.start : null;
    if (!start) return null;
    const unused = UNUSED_BINDING.exec(message);
    if (unused) {
      const name = unused[1];
      // The compiler reports a let/const binding at the declaration keyword,
      // not at the name, so find the name on the line from there.
      const lines = this.documentLines(uri);
      const line = lines && typeof lines[start.line] === 'string' ? lines[start.line] : null;
      if (!line) return null;
      const character = line.indexOf(name, start.character);
      if (character === -1) return null;
      return {
        title: `Rename '${name}' to '_${name}'`,
        kind: 'quickfix',
        diagnostics: [diagnostic],
        edit: {
          changes: {
            [uri]: [
              {
                range: {
                  start: { line: start.line, character },
                  end: { line: start.line, character: character + name.length },
                },
                newText: `_${name}`,
              },
            ],
          },
        },
      };
    }
    if (MISSING_SEMICOLON.test(message)) {
      const lines = this.documentLines(uri);
      if (!lines) return null;
      let previous = start.line - 1;
      while (previous >= 0 && lines[previous].trim() === '') previous--;
      if (previous < 0) return null;
      const line = lines[previous].trimEnd();
      if (line.endsWith(';')) return null;
      return {
        title: `Insert ';' at the end of line ${previous + 1}`,
        kind: 'quickfix',
        diagnostics: [diagnostic],
        edit: {
          changes: {
            [uri]: [
              {
                range: {
                  start: { line: previous, character: line.length },
                  end: { line: previous, character: line.length },
                },
                newText: ';',
              },
            ],
          },
        },
      };
    }
    return null;
  }

  documentText(uri) {
    const document = this.documents.get(uri);
    if (document && typeof document.text === 'string') return document.text;
    const file = filePath(uri);
    if (!file) return null;
    try {
      return fs.readFileSync(file, 'utf8');
    } catch {
      return null;
    }
  }

  documentLines(uri) {
    const text = this.documentText(uri);
    return text === null ? null : text.split('\n');
  }

  // The declaration of the identifier under the cursor: a parameter or local
  // of the enclosing function, a file-level declaration, or the declaration
  // an import names in the imported file.
  resolveSymbol(uri, analysis, token, targetCache) {
    const local = findDeclaration(analysis, token);
    if (local) return { ...local, uri };
    const imported = analysis.imports.get(token.text);
    if (!imported || imported.kind === 'namespace') return null;
    const file = filePath(uri);
    if (!file) return null;
    const target = resolveImport(file, imported.source);
    if (!target) return null;
    let targetAnalysis = targetCache ? targetCache.get(target) : null;
    if (!targetAnalysis) {
      let targetText;
      try {
        targetText = fs.readFileSync(target, 'utf8');
      } catch {
        return null;
      }
      targetAnalysis = analyzeDocument(targetText);
      if (targetCache) targetCache.set(target, targetAnalysis);
    }
    const declaration =
      imported.kind === 'default'
        ? findDefaultExport(targetAnalysis)
        : targetAnalysis.declarations.find(
            (d) => d.kind !== 'parameter' && d.name === imported.importedName
          );
    if (!declaration) return null;
    return { ...declaration, uri: pathToFileURL(target).href, source: imported.source };
  }

  // A member access (`value.member`): the member declared in the type of the
  // value before the dot, in this file or in the file the type is imported
  // from.
  memberSymbol(uri, analysis, token, cache, text) {
    const tokens = analysis.tokens;
    const index = tokens.indexOf(token);
    if (index < 2) return null;
    const dot = tokens[index - 1];
    if (!dot || dot.type !== 'punct' || dot.text !== '.') return null;
    const receiver = tokens[index - 2];
    if (!receiver || receiver.type !== 'identifier') return null;
    const found = this.resolveSymbol(uri, analysis, receiver, cache);
    if (!found) return null;
    const declared = declaredTypeName(found);
    if (!declared) return null;
    const typeName = declared.split('.').pop();
    const isType = (d) =>
      d.kind === 'class' || d.kind === 'interface' || d.kind === 'enum';
    const local = analysis.declarations.find(
      (d) => d.name === typeName && isType(d)
    );
    if (local) {
      const member = memberToken(analysis, local, token.text);
      if (!member) return null;
      return {
        uri,
        token: member,
        typeName,
        signature: (text.split('\n')[member.line] || '').trim(),
      };
    }
    const imported = analysis.imports.get(typeName);
    if (!imported) return null;
    const file = filePath(uri);
    if (!file) return null;
    const target = resolveImport(file, imported.source);
    if (!target) return null;
    let targetAnalysis = cache ? cache.get(target) : null;
    let targetText = null;
    if (!targetAnalysis) {
      try {
        targetText = fs.readFileSync(target, 'utf8');
      } catch {
        return null;
      }
      targetAnalysis = analyzeDocument(targetText);
      if (cache) cache.set(target, targetAnalysis);
    }
    const declaration = targetAnalysis.declarations.find(
      (d) => d.name === typeName && isType(d)
    );
    if (!declaration) return null;
    const member = memberToken(targetAnalysis, declaration, token.text);
    if (!member) return null;
    if (targetText === null) {
      try {
        targetText = fs.readFileSync(target, 'utf8');
      } catch {
        return null;
      }
    }
    return {
      uri: pathToFileURL(target).href,
      token: member,
      typeName,
      source: imported.source,
      signature: (targetText.split('\n')[member.line] || '').trim(),
    };
  }

  hover(params) {
    const uri = params && params.textDocument ? params.textDocument.uri : null;
    const position = params && params.position ? params.position : null;
    if (!uri || !position) return null;
    const text = this.documentText(uri);
    if (text === null) return null;
    const analysis = analyzeDocument(text);
    const token = tokenAtPosition(analysis.tokens, position);
    if (!token) return null;
    const found =
      this.resolveSymbol(uri, analysis, token) ||
      this.memberSymbol(uri, analysis, token, undefined, text);
    if (!found) return null;
    const value =
      '```tandem\n' +
      found.signature +
      '\n```' +
      (found.source ? `\n\nfrom \`${found.source}\`` : '');
    return {
      contents: { kind: 'markdown', value },
      range: {
        start: { line: token.line, character: token.character },
        end: { line: token.endLine, character: token.endCharacter },
      },
    };
  }

  definition(params) {
    const uri = params && params.textDocument ? params.textDocument.uri : null;
    const position = params && params.position ? params.position : null;
    if (!uri || !position) return null;
    const text = this.documentText(uri);
    if (text === null) return null;
    const analysis = analyzeDocument(text);
    const token = tokenAtPosition(analysis.tokens, position);
    if (!token) return null;
    const found =
      this.resolveSymbol(uri, analysis, token) ||
      this.memberSymbol(uri, analysis, token, undefined, text);
    if (!found) return null;
    return {
      uri: found.uri,
      range: {
        start: { line: found.token.line, character: found.token.character },
        end: { line: found.token.endLine, character: found.token.endCharacter },
      },
    };
  }

  // `textDocument/implementation`: the classes that implement the interface
  // under the cursor, or each implementing class's member of the same name
  // when the cursor is on an interface member.
  implementations(params) {
    const uri = params && params.textDocument ? params.textDocument.uri : null;
    const position = params && params.position ? params.position : null;
    if (!uri || !position) return null;
    const text = this.documentText(uri);
    if (text === null) return null;
    const analysis = analyzeDocument(text);
    const tokens = analysis.tokens;
    const token = tokenAtPosition(tokens, position);
    if (!token || token.type !== 'identifier') return null;
    const index = tokens.indexOf(token);
    const enclosing = enclosingTypeDeclaration(analysis, index);
    if (!enclosing || enclosing.declaration.kind !== 'interface') return null;
    const interfaceName = enclosing.declaration.name;
    const methodName =
      enclosing.declaration.token === token ? null : token.text;
    const locations = [];
    for (const declaration of analysis.declarations) {
      if (declaration.kind !== 'class') continue;
      if (!implementsInterface(analysis, declaration, interfaceName)) continue;
      const target = methodName
        ? memberToken(analysis, declaration, methodName)
        : declaration.token;
      if (!target) continue;
      locations.push({
        uri,
        range: {
          start: { line: target.line, character: target.character },
          end: { line: target.endLine, character: target.endCharacter },
        },
      });
    }
    return locations.length > 0 ? locations : null;
  }

  // The declaration of the type a symbol names.
  typeDefinition(params) {
    const uri = params && params.textDocument ? params.textDocument.uri : null;
    const position = params && params.position ? params.position : null;
    if (!uri || !position) return null;
    const text = this.documentText(uri);
    if (text === null) return null;
    const analysis = analyzeDocument(text);
    const token = tokenAtPosition(analysis.tokens, position);
    if (!token || token.type !== 'identifier') return null;
    const cache = new Map();
    const found = this.resolveSymbol(uri, analysis, token, cache);
    if (!found) return null;
    const declared = declaredTypeName(found);
    if (!declared) return null;
    const typeName = declared.split('.').pop();
    const isTypeDeclaration = (d) =>
      d.kind === 'class' ||
      d.kind === 'interface' ||
      d.kind === 'enum' ||
      d.kind === 'type';
    const local = analysis.declarations.find(
      (d) => d.name === typeName && isTypeDeclaration(d)
    );
    if (local) {
      return {
        uri,
        range: declarationRange(text, analysis.starts, analysis, local),
      };
    }
    const imported = analysis.imports.get(typeName);
    if (imported) {
      const target = this.resolveSymbol(uri, analysis, imported.token, cache);
      if (target && target.uri) {
        const targetText = this.documentText(target.uri);
        if (targetText !== null) {
          const targetAnalysis = analyzeDocument(targetText);
          const declaration = targetAnalysis.declarations.find(
            (d) => d.name === typeName && isTypeDeclaration(d)
          );
          if (declaration) {
            return {
              uri: target.uri,
              range: declarationRange(
                targetText,
                targetAnalysis.starts,
                targetAnalysis,
                declaration
              ),
            };
          }
        }
      }
    }
    return null;
  }

  analysisFor(uri, cache) {
    const text = this.documentText(uri);
    if (text === null) return null;
    const file = filePath(uri);
    if (file && cache && cache.has(file)) return cache.get(file);
    const analysis = analyzeDocument(text);
    if (file && cache) cache.set(file, analysis);
    return analysis;
  }

  // The call hierarchy: the function at the cursor, the calls into it, and the
  // calls it makes. A caller is the enclosing function; a call inside a class
  // member names the class, because a method has no declaration of its own.
  prepareCallHierarchy(params) {
    const uri = params && params.textDocument ? params.textDocument.uri : null;
    const position = params && params.position ? params.position : null;
    if (!uri || !position) return null;
    const text = this.documentText(uri);
    if (text === null) return null;
    const analysis = analyzeDocument(text);
    const token = tokenAtPosition(analysis.tokens, position);
    if (!token || token.type !== 'identifier') return null;
    const cache = new Map();
    const found = this.resolveSymbol(uri, analysis, token, cache);
    if (!found || (found.kind !== 'function' && found.kind !== 'extern')) return null;
    const foundAnalysis = found.uri === uri ? analysis : this.analysisFor(found.uri, cache);
    if (!foundAnalysis) return null;
    return [callItem(found.uri, foundAnalysis, found)];
  }

  incomingCalls(params) {
    const item = params && params.item;
    if (!item || typeof item.uri !== 'string' || !item.selectionRange) return null;
    const uri = item.uri;
    const text = this.documentText(uri);
    if (text === null) return null;
    const analysis = analyzeDocument(text);
    const token = tokenAtPosition(analysis.tokens, item.selectionRange.start);
    if (!token) return null;
    const cache = new Map();
    const found = this.resolveSymbol(uri, analysis, token, cache);
    if (!found || (found.kind !== 'function' && found.kind !== 'extern')) return null;

    const groups = new Map();
    const scan = (scanUri, scanAnalysis) => {
      for (let index = 0; index < scanAnalysis.tokens.length; index++) {
        if (!isCallSite(scanAnalysis.tokens, index)) continue;
        const site = scanAnalysis.tokens[index];
        if (site.text !== found.name) continue;
        const resolved = this.resolveSymbol(scanUri, scanAnalysis, site, cache);
        if (!sameSymbol(resolved, found)) continue;
        let from = null;
        const enclosing = enclosingFunctions(scanAnalysis.functions, index)[0];
        if (enclosing) {
          const nameToken = scanAnalysis.tokens[enclosing.nameIndex];
          from = callItem(scanUri, scanAnalysis, { name: nameToken.text, kind: 'function', token: nameToken });
        } else {
          const type = enclosingTypeDeclaration(scanAnalysis, index);
          if (type) from = callItem(scanUri, scanAnalysis, type.declaration);
        }
        if (!from) continue;
        const key = callKey(from);
        if (!groups.has(key)) groups.set(key, { from, fromRanges: [] });
        groups.get(key).fromRanges.push(tokenRange(site));
      }
    };
    scan(uri, analysis);
    for (const root of this.roots) {
      const directory = filePath(root);
      if (!directory) continue;
      const files = [];
      collectTandemFiles(directory, files);
      for (const file of files) {
        const fileUri = pathToFileURL(file).href;
        if (fileUri === uri) continue;
        let otherText;
        try {
          otherText = fs.readFileSync(file, 'utf8');
        } catch {
          continue;
        }
        scan(fileUri, analyzeDocument(otherText));
      }
    }
    return groups.size > 0 ? [...groups.values()] : null;
  }

  outgoingCalls(params) {
    const item = params && params.item;
    if (!item || typeof item.uri !== 'string' || !item.selectionRange) return null;
    const uri = item.uri;
    const text = this.documentText(uri);
    if (text === null) return null;
    const analysis = analyzeDocument(text);
    const token = tokenAtPosition(analysis.tokens, item.selectionRange.start);
    if (!token) return null;
    const cache = new Map();
    const found = this.resolveSymbol(uri, analysis, token, cache);
    if (!found || found.kind !== 'function') return null;
    const nameIndex = analysis.tokens.indexOf(token);
    const fn = analysis.functions.find((f) => f.nameIndex === nameIndex);
    if (!fn) return null;

    const groups = new Map();
    for (let index = fn.start; index <= fn.end; index++) {
      if (!isCallSite(analysis.tokens, index)) continue;
      const site = analysis.tokens[index];
      const callee = this.resolveSymbol(uri, analysis, site, cache);
      if (!callee) continue;
      if (callee.kind !== 'function' && callee.kind !== 'extern') continue;
      const calleeAnalysis = callee.uri === uri ? analysis : this.analysisFor(callee.uri, cache);
      if (!calleeAnalysis) continue;
      const to = callItem(callee.uri, calleeAnalysis, callee);
      const key = callKey(to);
      if (!groups.has(key)) groups.set(key, { to, fromRanges: [] });
      groups.get(key).fromRanges.push(tokenRange(site));
    }
    return groups.size > 0 ? [...groups.values()] : null;
  }

  // The declaration of a class, interface or enum a name refers to: locally,
  // or through an import.
  resolveTypeName(uri, analysis, name, cache) {
    const local = analysis.declarations.find(
      (d) =>
        d.name === name &&
        (d.kind === 'class' || d.kind === 'interface' || d.kind === 'enum')
    );
    if (local) return { ...local, uri };
    const imported = analysis.imports.get(name);
    if (!imported || imported.kind === 'namespace') return null;
    const file = filePath(uri);
    if (!file) return null;
    const target = resolveImport(file, imported.source);
    if (!target) return null;
    let targetAnalysis = cache ? cache.get(target) : null;
    if (!targetAnalysis) {
      let targetText;
      try {
        targetText = fs.readFileSync(target, 'utf8');
      } catch {
        return null;
      }
      targetAnalysis = analyzeDocument(targetText);
      if (cache) cache.set(target, targetAnalysis);
    }
    const declaration = targetAnalysis.declarations.find(
      (d) =>
        d.name === (imported.importedName || name) &&
        (d.kind === 'class' || d.kind === 'interface' || d.kind === 'enum')
    );
    if (!declaration) return null;
    return { ...declaration, uri: pathToFileURL(target).href };
  }

  prepareTypeHierarchy(params) {
    const uri = params && params.textDocument ? params.textDocument.uri : null;
    const position = params && params.position ? params.position : null;
    if (!uri || !position) return null;
    const text = this.documentText(uri);
    if (text === null) return null;
    const analysis = analyzeDocument(text);
    const token = tokenAtPosition(analysis.tokens, position);
    if (!token || token.type !== 'identifier') return null;
    const cache = new Map();
    const found = this.resolveTypeName(uri, analysis, token.text, cache);
    if (!found) return null;
    const foundAnalysis = found.uri === uri ? analysis : this.analysisFor(found.uri, cache);
    if (!foundAnalysis) return null;
    return [typeItem(found.uri, foundAnalysis, found)];
  }

  supertypes(params) {
    const item = params && params.item;
    if (!item || typeof item.uri !== 'string' || !item.selectionRange) return null;
    const uri = item.uri;
    const text = this.documentText(uri);
    if (text === null) return null;
    const analysis = analyzeDocument(text);
    const token = tokenAtPosition(analysis.tokens, item.selectionRange.start);
    if (!token || token.type !== 'identifier') return null;
    const cache = new Map();
    const found = this.resolveTypeName(uri, analysis, token.text, cache);
    if (!found) return null;
    const foundAnalysis = found.uri === uri ? analysis : this.analysisFor(found.uri, cache);
    if (!foundAnalysis) return null;

    const names = [
      ...typeClauseNames(foundAnalysis, found, 'extends'),
      ...typeClauseNames(foundAnalysis, found, 'implements'),
    ];
    const items = [];
    const seen = new Set();
    for (const name of names) {
      const parent = this.resolveTypeName(found.uri, foundAnalysis, name, cache);
      if (!parent) continue;
      const parentAnalysis =
        parent.uri === found.uri ? foundAnalysis : this.analysisFor(parent.uri, cache);
      if (!parentAnalysis) continue;
      const entry = typeItem(parent.uri, parentAnalysis, parent);
      const key = `${entry.uri}:${entry.name}:${entry.selectionRange.start.line}`;
      if (seen.has(key)) continue;
      seen.add(key);
      items.push(entry);
    }
    return items.length > 0 ? items : null;
  }

  subtypes(params) {
    const item = params && params.item;
    if (!item || typeof item.uri !== 'string' || !item.selectionRange) return null;
    const uri = item.uri;
    const text = this.documentText(uri);
    if (text === null) return null;
    const analysis = analyzeDocument(text);
    const token = tokenAtPosition(analysis.tokens, item.selectionRange.start);
    if (!token || token.type !== 'identifier') return null;
    const cache = new Map();
    const found = this.resolveTypeName(uri, analysis, token.text, cache);
    if (!found) return null;
    const foundAnalysis = found.uri === uri ? analysis : this.analysisFor(found.uri, cache);
    if (!foundAnalysis) return null;

    const items = [];
    for (const declaration of foundAnalysis.declarations) {
      if (declaration.kind !== 'class' && declaration.kind !== 'interface') continue;
      const clauses = [
        ...typeClauseNames(foundAnalysis, declaration, 'extends'),
        ...typeClauseNames(foundAnalysis, declaration, 'implements'),
      ];
      if (!clauses.includes(found.name)) continue;
      items.push(typeItem(found.uri, foundAnalysis, declaration));
    }
    return items.length > 0 ? items : null;
  }

  references(params) {
    const uri = params && params.textDocument ? params.textDocument.uri : null;
    const position = params && params.position ? params.position : null;
    if (!uri || !position) return null;
    const includeDeclaration = !!(params.context && params.context.includeDeclaration);
    const text = this.documentText(uri);
    if (text === null) return null;
    const analysis = analyzeDocument(text);
    const token = tokenAtPosition(analysis.tokens, position);
    if (!token) return null;
    const cache = new Map();
    const found = this.resolveSymbol(uri, analysis, token, cache);
    if (!found) return null;
    const locations = [];
    const seen = new Set();
    const add = (targetUri, t) => {
      const key = `${targetUri}:${t.line}:${t.character}`;
      if (seen.has(key)) return;
      seen.add(key);
      locations.push({ uri: targetUri, range: tokenRange(t) });
    };
    for (const t of analysis.tokens) {
      if (t.type !== 'identifier') continue;
      const resolved = this.resolveSymbol(uri, analysis, t, cache);
      if (!sameSymbol(resolved, found)) continue;
      if (
        !includeDeclaration &&
        resolved.uri === uri &&
        t.line === found.token.line &&
        t.character === found.token.character
      ) {
        continue;
      }
      add(uri, t);
    }
    if (found.uri !== uri) {
      const targetFile = filePath(found.uri);
      const targetAnalysis = targetFile ? cache.get(targetFile) : null;
      if (targetAnalysis) {
        for (const t of targetAnalysis.tokens) {
          if (t.type !== 'identifier') continue;
          const resolved = this.resolveSymbol(found.uri, targetAnalysis, t, cache);
          if (!sameSymbol(resolved, found)) continue;
          if (
            !includeDeclaration &&
            t.line === found.token.line &&
            t.character === found.token.character
          ) {
            continue;
          }
          add(found.uri, t);
        }
      }
    }
    return locations;
  }

  documentHighlights(params) {
    const uri = params && params.textDocument ? params.textDocument.uri : null;
    const position = params && params.position ? params.position : null;
    if (!uri || !position) return null;
    const text = this.documentText(uri);
    if (text === null) return null;
    const analysis = analyzeDocument(text);
    const token = tokenAtPosition(analysis.tokens, position);
    if (!token || token.type !== 'identifier') return null;
    const cache = new Map();
    const found = this.resolveSymbol(uri, analysis, token, cache);
    if (!found) return null;
    const highlights = [];
    const seen = new Set();
    for (const t of analysis.tokens) {
      if (t.type !== 'identifier') continue;
      const resolved = this.resolveSymbol(uri, analysis, t, cache);
      if (!sameSymbol(resolved, found)) continue;
      const key = `${t.line}:${t.character}`;
      if (seen.has(key)) continue;
      seen.add(key);
      const imported = analysis.imports.get(t.text);
      const isDeclaration =
        (found.uri === uri && t.line === found.token.line && t.character === found.token.character) ||
        (imported && imported.token === t);
      highlights.push({ range: tokenRange(t), kind: isDeclaration ? 3 : 2 });
    }
    if (highlights.length === 0) return null;
    highlights.sort(
      (a, b) =>
        a.range.start.line - b.range.start.line ||
        a.range.start.character - b.range.start.character
    );
    return highlights;
  }

  // Semantic tokens for identifiers: a declaration's name, a name that
  // resolves to one, a member after a dot and a namespace import.
  semanticTokens(params) {
    const uri = params && params.textDocument ? params.textDocument.uri : null;
    if (!uri) return null;
    const text = this.documentText(uri);
    if (text === null) return null;
    const analysis = analyzeDocument(text);
    const cache = new Map();
    const declared = new Map(analysis.declarations.map((d) => [d.token, d]));
    const data = [];
    let line = 0;
    let character = 0;
    for (let index = 0; index < analysis.tokens.length; index++) {
      const token = analysis.tokens[index];
      if (token.type !== 'identifier' || token.line !== token.endLine) continue;
      let type = null;
      let modifiers = 0;
      const declaration = declared.get(token);
      if (declaration) {
        type = SEMANTIC_DECLARATION_KINDS[declaration.kind] || null;
        modifiers |= 1;
        if (declaration.kind === 'const') modifiers |= 2;
      } else {
        const before = analysis.tokens[index - 1];
        const imported = analysis.imports.get(token.text);
        if (before && before.type === 'punct' && before.text === '.') {
          type = 'property';
        } else if (imported && imported.kind === 'namespace') {
          type = 'namespace';
        } else {
          const found = this.resolveSymbol(uri, analysis, token, cache);
          if (found) type = SEMANTIC_DECLARATION_KINDS[found.kind] || null;
        }
      }
      const typeIndex = type === null ? -1 : SEMANTIC_TOKEN_TYPES.indexOf(type);
      const length = token.endCharacter - token.character;
      if (typeIndex < 0 || length <= 0) continue;
      const deltaLine = token.line - line;
      data.push(
        deltaLine,
        deltaLine === 0 ? token.character - character : token.character,
        length,
        typeIndex,
        modifiers
      );
      line = token.line;
      character = token.character;
    }
    return { data };
  }

  documentLinks(params) {
    const uri = params && params.textDocument ? params.textDocument.uri : null;
    if (!uri) return null;
    const text = this.documentText(uri);
    if (text === null) return null;
    const analysis = analyzeDocument(text);
    const file = filePath(uri);
    const links = [];
    const seen = new Set();
    for (const imported of analysis.imports.values()) {
      const token = imported.sourceToken;
      if (!token) continue;
      const key = `${token.line}:${token.character}`;
      if (seen.has(key)) continue;
      seen.add(key);
      const link = { range: tokenRange(token), tooltip: `Open ${imported.source}` };
      if (file) {
        const target = resolveImport(file, imported.source);
        if (target) link.target = pathToFileURL(target).href;
      }
      links.push(link);
    }
    links.sort(
      (a, b) =>
        a.range.start.line - b.range.start.line ||
        a.range.start.character - b.range.start.character
    );
    return links;
  }

  // Completions after a dot: the members of the receiver's type.
  memberCompletions(uri, analysis, position, cache, match) {
    const receiverToken = tokenAtPosition(analysis.tokens, {
      line: position.line,
      character: match.index,
    });
    if (!receiverToken || receiverToken.type !== 'identifier') return null;
    const found = this.resolveSymbol(uri, analysis, receiverToken, cache);
    if (!found) return null;
    const declared = declaredTypeName(found);
    if (!declared) return null;
    const typeName = declared.split('.').pop();
    const prefix = match[2] || '';
    let members = typeMembers(analysis, typeName);
    if (!members) {
      const imported = analysis.imports.get(typeName);
      if (imported) {
        const target = this.resolveSymbol(uri, analysis, imported.token, cache);
        if (target && target.uri) {
          const text = this.documentText(target.uri);
          if (text !== null) {
            members = typeMembers(analyzeDocument(text), typeName);
          }
        }
      }
    }
    if (!members) return null;
    const items = [];
    for (const member of members.members) {
      if (prefix && !member.name.startsWith(prefix)) continue;
      items.push({
        label: member.name,
        kind: member.kind === 'method' ? 2 : member.kind === 'enum' ? 20 : 5,
        detail: `${typeName} ${member.kind}`,
      });
    }
    return items;
  }

  // Completions inside an import's braces: the names the imported module
  // exports.
  importNameCompletions(uri, analysis, position, text) {
    const tokens = analysis.tokens;
    const fromIndex = tokens.findIndex(
      (t) =>
        t.line === position.line &&
        t.character > position.character &&
        t.type === 'identifier' &&
        t.text === 'from'
    );
    if (fromIndex < 1) return null;
    const sourceToken = tokens[fromIndex + 1];
    if (!sourceToken || sourceToken.type !== 'string') return null;
    let open = null;
    for (let i = 0; i < fromIndex; i++) {
      const t = tokens[i];
      if (t.line !== position.line || t.type !== 'punct') continue;
      if (t.endCharacter > position.character) continue;
      if (t.text === '{') open = t;
      if (t.text === '}' && open) open = null;
    }
    if (!open || open.endCharacter > position.character) return null;
    const file = filePath(uri);
    if (!file) return null;
    const target = resolveImport(file, sourceToken.text);
    if (!target) return { isIncomplete: false, items: [] };
    let targetText;
    try {
      targetText = fs.readFileSync(target, 'utf8');
    } catch {
      return { isIncomplete: false, items: [] };
    }
    const line = text.split('\n')[position.line] || '';
    const match = /[A-Za-z_$][A-Za-z0-9_$]*$/.exec(line.slice(0, position.character));
    const prefix = match ? match[0] : '';
    const items = [];
    for (const declaration of exportedDeclarations(analyzeDocument(targetText))) {
      if (prefix && !declaration.name.startsWith(prefix)) continue;
      items.push({
        label: declaration.name,
        kind: COMPLETION_KINDS[declaration.kind] || 6,
        detail: declaration.signature,
      });
    }
    return { isIncomplete: false, items };
  }

  // Completions inside an import source string: the `.tdm` files and folders
  // under the directory the string names.
  importPathCompletions(uri, analysis, position) {
    const tokens = analysis.tokens;
    const token = tokens.find((t) => {
      if (t.type !== 'string' || t.line !== position.line) return false;
      if (position.character < t.character) return false;
      return t.endLine === t.line ? position.character <= t.endCharacter : true;
    });
    if (!token) return null;
    const prev = tokens[tokens.indexOf(token) - 1];
    if (!prev || prev.type !== 'identifier' || prev.text !== 'from') return null;
    const file = filePath(uri);
    if (!file) return null;
    const firstLine = token.text.split('\n')[0];
    const typedLength = Math.max(position.character - token.character - 1, 0);
    const typed = firstLine.slice(0, Math.min(typedLength, firstLine.length));
    if (typed && !typed.startsWith('.')) return { isIncomplete: false, items: [] };
    const slash = typed.lastIndexOf('/');
    const dirPart = typed ? typed.slice(0, slash + 1) : './';
    const prefix = typed ? typed.slice(slash + 1) : '';
    const directory = path.resolve(path.dirname(file), dirPart);
    let entries;
    try {
      entries = fs.readdirSync(directory, { withFileTypes: true });
    } catch {
      return { isIncomplete: false, items: [] };
    }
    const range = {
      start: { line: token.line, character: token.character + 1 },
      end: {
        line: token.line,
        character:
          token.endLine === token.line
            ? token.endCharacter - 1
            : token.character + 1 + firstLine.length,
      },
    };
    const items = [];
    for (const entry of entries) {
      if (!entry.name.startsWith(prefix)) continue;
      if (entry.isDirectory()) {
        items.push({
          label: dirPart + entry.name + '/',
          kind: 19,
          detail: 'folder',
          sortText: `0${entry.name}`,
          textEdit: { range, newText: dirPart + entry.name + '/' },
        });
        continue;
      }
      if (!entry.name.endsWith('.tdm')) continue;
      items.push({
        label: dirPart + entry.name,
        kind: 17,
        detail: 'tandem module',
        sortText: `1${entry.name}`,
        textEdit: { range, newText: dirPart + entry.name },
      });
    }
    items.sort((a, b) => (a.sortText < b.sortText ? -1 : a.sortText > b.sortText ? 1 : 0));
    return { isIncomplete: false, items };
  }

  completions(params) {
    const uri = params && params.textDocument ? params.textDocument.uri : null;
    const position = params && params.position ? params.position : null;
    if (!uri || !position) return null;
    const text = this.documentText(uri);
    if (text === null) return null;
    const analysis = analyzeDocument(text);
    const importNames = this.importNameCompletions(uri, analysis, position, text);
    if (importNames) return importNames;
    const importItems = this.importPathCompletions(uri, analysis, position);
    if (importItems) return importItems;
    const cache = new Map();
    const memberLine = text.split('\n')[position.line] || '';
    const memberBefore = memberLine.slice(0, position.character);
    const member = /([A-Za-z_$][A-Za-z0-9_$]*)\.([A-Za-z_$][A-Za-z0-9_$]*)?$/.exec(
      memberBefore
    );
    if (member) {
      const items = this.memberCompletions(uri, analysis, position, cache, member);
      if (items) return { isIncomplete: false, items };
    }
    const enclosing = analysis.functions.filter(
      (fn) => position.line >= fn.startLine && position.line <= fn.endLine
    );
    const declarations = analysis.declarations
      .filter(
        (d) =>
          d.scope === null ||
          enclosing.some((fn) => fn.start === d.scope.start && fn.end === d.scope.end)
      )
      .sort((a, b) => (a.scope === null ? 1 : 0) - (b.scope === null ? 1 : 0));
    const items = [];
    const seen = new Set();
    const add = (item) => {
      if (seen.has(item.label)) return;
      seen.add(item.label);
      items.push(item);
    };
    for (const d of declarations) {
      add({
        label: d.name,
        kind: COMPLETION_KINDS[d.kind] || 6,
        detail: d.signature,
      });
    }
    for (const [localName, imported] of analysis.imports) {
      let kind = imported.kind === 'namespace' ? 9 : 3;
      if (imported.kind !== 'namespace') {
        const found = this.resolveSymbol(uri, analysis, imported.token, cache);
        if (found) kind = COMPLETION_KINDS[found.kind] || kind;
      }
      add({ label: localName, kind, detail: `from ${imported.source}` });
    }
    for (const keyword of KEYWORDS) {
      add({ label: keyword, kind: 14, detail: 'keyword' });
    }
    const line = text.split('\n')[position.line] || '';
    const before = line.slice(0, position.character);
    const match = /[A-Za-z_$][A-Za-z0-9_$]*$/.exec(before);
    const prefix = match ? match[0] : '';
    const filtered = prefix ? items.filter((item) => item.label.startsWith(prefix)) : items;
    return { isIncomplete: false, items: filtered };
  }

  prepareRename(params) {
    const uri = params && params.textDocument ? params.textDocument.uri : null;
    const position = params && params.position ? params.position : null;
    if (!uri || !position) return null;
    const text = this.documentText(uri);
    if (text === null) return null;
    const analysis = analyzeDocument(text);
    const token = tokenAtPosition(analysis.tokens, position);
    if (!token || token.type !== 'identifier') return null;
    const found = this.resolveSymbol(uri, analysis, token);
    if (!found) return null;
    return { range: tokenRange(token), placeholder: token.text };
  }

  rename(params) {
    const uri = params && params.textDocument ? params.textDocument.uri : null;
    const position = params && params.position ? params.position : null;
    const newName = params && typeof params.newName === 'string' ? params.newName : null;
    if (!uri || !position || !newName) return null;
    if (!/^[A-Za-z_$][A-Za-z0-9_$]*$/.test(newName)) return null;
    const text = this.documentText(uri);
    if (text === null) return null;
    const analysis = analyzeDocument(text);
    const token = tokenAtPosition(analysis.tokens, position);
    if (!token || token.type !== 'identifier') return null;
    const cache = new Map();
    const found = this.resolveSymbol(uri, analysis, token, cache);
    if (!found) return null;
    const imported = analysis.imports.get(token.text);
    const currentFileOnly =
      !!imported && (imported.kind === 'default' || imported.importedName !== token.text);
    const changes = {};
    const seen = new Set();
    const add = (targetUri, t) => {
      const key = `${targetUri}:${t.line}:${t.character}`;
      if (seen.has(key)) return;
      seen.add(key);
      if (!changes[targetUri]) changes[targetUri] = [];
      changes[targetUri].push({ range: tokenRange(t), newText: newName });
    };
    for (const t of analysis.tokens) {
      if (t.type !== 'identifier') continue;
      const resolved = this.resolveSymbol(uri, analysis, t, cache);
      if (!sameSymbol(resolved, found)) continue;
      add(uri, t);
    }
    if (!currentFileOnly && found.uri !== uri) {
      const targetFile = filePath(found.uri);
      let targetAnalysis = targetFile ? cache.get(targetFile) : null;
      if (!targetAnalysis && targetFile) {
        try {
          targetAnalysis = analyzeDocument(fs.readFileSync(targetFile, 'utf8'));
          cache.set(targetFile, targetAnalysis);
        } catch {
          targetAnalysis = null;
        }
      }
      if (targetAnalysis) {
        for (const t of targetAnalysis.tokens) {
          if (t.type !== 'identifier') continue;
          const resolved = this.resolveSymbol(found.uri, targetAnalysis, t, cache);
          if (!sameSymbol(resolved, found)) continue;
          add(found.uri, t);
        }
      }
    }
    for (const targetUri of Object.keys(changes)) {
      changes[targetUri].sort(
        (a, b) =>
          a.range.start.line - b.range.start.line ||
          a.range.start.character - b.range.start.character
      );
    }
    if (Object.keys(changes).length === 0) return null;
    return { changes };
  }

  documentSymbols(params) {
    const uri = params && params.textDocument ? params.textDocument.uri : null;
    if (!uri) return null;
    const text = this.documentText(uri);
    if (text === null) return null;
    const analysis = analyzeDocument(text);
    const symbols = [];
    for (const declaration of analysis.declarations) {
      if (declaration.scope !== null) continue;
      const symbol = {
        name: declaration.name,
        kind: SYMBOL_KINDS[declaration.kind] || 13,
        range: declarationRange(text, analysis.starts, analysis, declaration),
        selectionRange: tokenRange(declaration.token),
      };
      if (declaration.kind === 'function') {
        const fn = analysis.functions.find((f) => analysis.tokens[f.nameIndex] === declaration.token);
        if (fn) {
          const children = analysis.declarations
            .filter(
              (d) =>
                d.kind === 'parameter' &&
                d.scope &&
                d.scope.start === fn.start &&
                d.scope.end === fn.end
            )
            .map((d) => ({
              name: d.name,
              kind: SYMBOL_KINDS.parameter,
              range: tokenRange(d.token),
              selectionRange: tokenRange(d.token),
            }));
          if (children.length) symbol.children = children;
        }
      }
      symbols.push(symbol);
    }
    return symbols;
  }

  // Project-wide symbol search: every top-level declaration in every .tdm file
  // under the workspace roots, filtered by the query. Open buffers win over the
  // text on disk, so an unsaved declaration is searchable too.
  // Every Tandem file of the workspace: the walk under each root plus any
  // open document that lives outside them.
  workspaceUris() {
    const files = [];
    for (const root of this.roots) {
      const directory = filePath(root);
      if (directory) collectTandemFiles(directory, files);
    }
    const uris = files.map((file) => pathToFileURL(file).href);
    for (const uri of this.documents.keys()) {
      if (!uris.includes(uri)) uris.push(uri);
    }
    return uris;
  }

  // Imports follow a file that moves: for every workspace document, an import
  // source string that resolved to the old path is rewritten relative to the
  // importing file, keeping the style the original used.
  filesToRename(params) {
    const files = params && Array.isArray(params.files) ? params.files : [];
    const changes = {};
    for (const file of files) {
      const oldFile = file && file.oldUri ? filePath(file.oldUri) : null;
      const newFile = file && file.newUri ? filePath(file.newUri) : null;
      if (!oldFile || !newFile || oldFile === newFile) continue;
      if (!oldFile.endsWith('.tdm') || !newFile.endsWith('.tdm')) continue;
      for (const uri of this.workspaceUris()) {
        const text = this.documentText(uri);
        if (text === null) continue;
        const fromFile = filePath(uri);
        if (!fromFile || fromFile === oldFile) continue;
        const analysis = analyzeDocument(text);
        const edits = [];
        const seen = new Set();
        for (const imported of analysis.imports.values()) {
          const token = imported.sourceToken;
          if (!token || token.line !== token.endLine) continue;
          const key = `${token.line}:${token.character}`;
          if (seen.has(key)) continue;
          seen.add(key);
          if (resolveImport(fromFile, imported.source) !== oldFile) continue;
          const source = relativeImportSource(fromFile, newFile, imported.source);
          if (source === imported.source) continue;
          edits.push({
            range: {
              start: { line: token.line, character: token.character + 1 },
              end: { line: token.endLine, character: token.endCharacter - 1 },
            },
            newText: source,
          });
        }
        if (edits.length > 0) changes[uri] = edits;
      }
    }
    return Object.keys(changes).length > 0 ? { changes } : null;
  }

  workspaceSymbols(params) {
    const query = params && typeof params.query === 'string' ? params.query : '';
    const needle = query.toLowerCase();
    const uris = this.workspaceUris();
    const symbols = [];
    for (const uri of uris) {
      const text = this.documentText(uri);
      if (text === null) continue;
      const analysis = analyzeDocument(text);
      for (const declaration of analysis.declarations) {
        if (declaration.scope !== null) continue;
        if (needle && !declaration.name.toLowerCase().includes(needle)) continue;
        symbols.push({
          name: declaration.name,
          kind: SYMBOL_KINDS[declaration.kind] || 13,
          location: {
            uri,
            range: declarationRange(text, analysis.starts, analysis, declaration),
          },
        });
      }
    }
    return symbols;
  }

  signatureHelp(params) {
    const uri = params && params.textDocument ? params.textDocument.uri : null;
    const position = params && params.position ? params.position : null;
    if (!uri || !position) return null;
    const text = this.documentText(uri);
    if (text === null) return null;
    const analysis = analyzeDocument(text);
    const call = callAtPosition(analysis, position);
    if (!call) return null;
    const found = this.resolveSymbol(uri, analysis, call.callee);
    if (!found || (found.kind !== 'function' && found.kind !== 'extern')) return null;
    const parameters = signatureParameters(found.signature);
    const activeParameter =
      parameters.length > 0 ? Math.max(0, Math.min(call.activeParameter, parameters.length - 1)) : 0;
    return {
      signatures: [
        {
          label: found.signature,
          parameters,
        },
      ],
      activeSignature: 0,
      activeParameter,
    };
  }

  inlayHints(params) {
    const uri = params && params.textDocument ? params.textDocument.uri : null;
    const range = params && params.range ? params.range : null;
    if (!uri) return null;
    const text = this.documentText(uri);
    if (text === null) return null;
    const analysis = analyzeDocument(text);
    const { tokens } = analysis;
    const hints = [];
    for (let i = 0; i < tokens.length; i++) {
      const token = tokens[i];
      if (token.type !== 'punct' || token.text !== '(') continue;
      const callee = tokens[i - 1];
      if (!callee || callee.type !== 'identifier') continue;
      const found = this.resolveSymbol(uri, analysis, callee);
      if (!found || (found.kind !== 'function' && found.kind !== 'extern')) continue;
      if (found.token === callee) continue;
      const parameters = signatureParameters(found.signature);
      if (parameters.length === 0) continue;
      const call = callArguments(tokens, i);
      if (call.closeIndex === -1) continue;
      for (let a = 0; a < call.args.length && a < parameters.length; a++) {
        const argToken = tokens[call.args[a]];
        if (!argToken) continue;
        const match = /^([A-Za-z_$][A-Za-z0-9_$]*)/.exec(parameters[a].label);
        const parameterName = match ? match[1] : parameters[a].label;
        if (argToken.type === 'identifier' && argToken.text === parameterName) continue;
        const position = { line: argToken.line, character: argToken.character };
        if (range && !positionInRange(position, range)) continue;
        hints.push({
          position,
          label: parameterName + ':',
          kind: 2,
        });
      }
    }
    hints.sort((a, b) => a.position.line - b.position.line || a.position.character - b.position.character);
    return hints;
  }

  format(uri) {
    const file = filePath(uri);
    if (!file) return null;
    const document = this.documents.get(uri);
    let text;
    try {
      text = document && typeof document.text === 'string' ? document.text : fs.readFileSync(file, 'utf8');
    } catch {
      return null;
    }
    let scratchDir;
    try {
      scratchDir = fs.mkdtempSync(path.join(os.tmpdir(), 'tdm-lsp-'));
      const scratch = path.join(scratchDir, path.basename(file));
      fs.writeFileSync(scratch, text);
      const formatted = run(['fmt', scratch], scratchDir);
      if (formatted.status !== 0) return null;
      const result = fs.readFileSync(scratch, 'utf8');
      if (result === text) return null;
      const lineCount = text.split('\n').length;
      return [
        {
          range: {
            start: { line: 0, character: 0 },
            end: { line: lineCount + 1, character: 0 },
          },
          newText: result,
        },
      ];
    } catch {
      return null;
    } finally {
      if (scratchDir) {
        try {
          fs.rmSync(scratchDir, { recursive: true, force: true });
        } catch {
          /* the scratch directory is gone already */
        }
      }
    }
  }
}

new Server().listen();
