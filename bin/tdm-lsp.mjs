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
import { fileURLToPath } from 'node:url';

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

class Server {
  constructor() {
    this.documents = new Map(); // uri -> { text, version }
    this.diagnostics = new Map(); // uri -> diagnostics from the last publish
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
    switch (method) {
      case 'initialize':
        this.send({
          id,
          result: {
            serverInfo: { name: 'tdm-lsp', version: '0.1.0' },
            capabilities: {
              textDocumentSync: { openClose: true, change: 1, save: { includeText: false } },
              documentFormattingProvider: true,
              codeActionProvider: { codeActionKinds: ['quickfix'] },
            },
          },
        });
        return;
      case 'initialized':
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
      default:
        if (id !== undefined) this.send({ id, result: null });
    }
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

  documentLines(uri) {
    const document = this.documents.get(uri);
    if (document && typeof document.text === 'string') return document.text.split('\n');
    const file = filePath(uri);
    if (!file) return null;
    try {
      return fs.readFileSync(file, 'utf8').split('\n');
    } catch {
      return null;
    }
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
