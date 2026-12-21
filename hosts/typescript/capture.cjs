// Inspect a typed declaration without loading it as JavaScript. The portable
// normalizer checks the resulting tree and inserts explicit option nodes.
"use strict";
const path = require("node:path");
const ts = require("typescript");

const operators = new Map([
  ["&&", "and"], ["||", "or"], ["===", "="], ["!==", "not="],
  ...["+", "-", "<", ">", "<=", ">="].map(op => [op, op]),
]);
const bytes = (a, b) => Buffer.compare(Buffer.from(a), Buffer.from(b));
const by = key => (a, b) => bytes(a[key], b[key]);

function capture(filename) {
  const program = ts.createProgram([filename, path.join(__dirname, "machine.d.ts")], {
    strict: true, noEmit: true, types: [], lib: ["lib.es2022.d.ts"],
    target: ts.ScriptTarget.ES2022,
  });
  const file = program.getSourceFile(filename);
  if (!file) throw Error(`cannot read ${filename}`);
  function at(node) {
    const { line, character } = file.getLineAndCharacterOfPosition(node.getStart(file));
    return `${filename}:${line + 1}:${character + 1}`;
  }
  function check(ok, node, reason) {
    if (!ok) throw Error(`${at(node)}: ${reason}`);
  }
  function diagnostics(errors) {
    if (errors.length) {
      const e = errors[0];
      const loc = e.file ? e.file.getLineAndCharacterOfPosition(e.start) : null;
      const where = loc ? `${e.file.fileName}:${loc.line + 1}:${loc.character + 1}` : filename;
      throw Error(`${where}: ${ts.flattenDiagnosticMessageText(e.messageText, " ")}`);
    }
  }
  diagnostics(program.getSyntacticDiagnostics());

  function string(node) {
    check(ts.isStringLiteral(node), node, "expected a string literal");
    check(node.text.isWellFormed(), node, "expected a well-formed Unicode string");
    return node.text;
  }
  // Field keys use their exact spelling. Only identifiers that cannot be
  // quoted (functions and parameters) need the reversible dollar escapes.
  function binding(node) {
    check(ts.isIdentifier(node), node, "expected an identifier");
    const escapes = { q: "?", h: "-", x: "!", $: "$" };
    return node.text.replace(/\$(.?)/gu, (_, code) => {
      check(Object.hasOwn(escapes, code), node, "unknown name escape in " + node.text);
      return escapes[code];
    });
  }
  function key(node) {
    return ts.isIdentifier(node) ? node.text : string(node);
  }
  function type(node) {
    if (node.kind === ts.SyntaxKind.BigIntKeyword) return { kind: "int" };
    if (node.kind === ts.SyntaxKind.BooleanKeyword) return { kind: "bool" };
    if (node.kind === ts.SyntaxKind.StringKeyword) return { kind: "str" };
    check(ts.isUnionTypeNode(node), node, "expected bigint, boolean, string or string union");
    const values = node.types.map(t => {
      check(ts.isLiteralTypeNode(t), t, "expected enum literal");
      return string(t.literal);
    });
    return { kind: "enum", values: [...new Set(values)].sort(bytes) };
  }
  function fields(node, variant = false) {
    check(ts.isTypeLiteralNode(node), node, "expected record type");
    const fields = [];
    const names = new Set(variant ? [] : ["type"]);
    let kind;
    for (const p of node.members) {
      check(ts.isPropertySignature(p) && p.type, p, "expected typed field");
      const name = key(p.name);
      check(name && !names.has(name), p, "duplicate or reserved field " + name);
      names.add(name);
      if (variant && name === "type") {
        check(!p.questionToken && ts.isLiteralTypeNode(p.type), p, "expected literal input tag");
        kind = string(p.type.literal);
      } else {
        const t = type(p.type);
        fields.push({ name, type: p.questionToken ? { kind: "option", of: t } : t });
      }
    }
    fields.sort(by("name"));
    if (!variant) return fields;
    check(kind, node, "missing input tag");
    return { kind, fields };
  }
  function parameters(fn, optional = false) {
    const names = new Set();
    return fn.parameters.map(p => {
      check(ts.isIdentifier(p.name) && !p.initializer && !p.dotDotDotToken &&
            (optional || !p.questionToken) && !["undefined", "defaultValue"].includes(p.name.text),
            p, "expected plain parameter");
      const name = binding(p.name);
      check(!names.has(name), p, "duplicate parameter " + name);
      names.add(name);
      return name;
    });
  }
  function typed(fn) {
    return parameters(fn, true).map((name, i) => {
      const p = fn.parameters[i];
      check(p.type, p, "missing parameter type");
      const t = type(p.type);
      return { name, type: p.questionToken ? { kind: "option", of: t } : t };
    });
  }
  function unwrap(n) {
    while (ts.isParenthesizedExpression(n)) n = n.expression;
    return n;
  }
  function object(node, keys) {
    const n = unwrap(node);
    check(ts.isObjectLiteralExpression(n), n, "expected record literal");
    const result = Object.create(null);
    for (const p of n.properties) {
      check(ts.isPropertyAssignment(p) && (ts.isIdentifier(p.name) || ts.isStringLiteral(p.name)),
            p, "expected named property");
      const key = p.name.text;
      check(!Object.hasOwn(result, key) && (!keys || keys.includes(key)), p, `unexpected property ${key}`);
      result[key] = p.initializer;
    }
    for (const k of keys ?? []) check(Object.hasOwn(result, k), n, `missing ${k}`);
    return result;
  }
  function array(n) {
    check(ts.isArrayLiteralExpression(n), n, "expected array literal");
    return n.elements;
  }
  const helpers = [];
  // These declarations share a namespace in v1. Diagnose a collision at
  // the second source spelling, including conflicts across different kinds.
  const declarations = new Set();
  function declare(name, node) {
    check(name && !declarations.has(name), node, "duplicate or empty declaration " + name);
    declarations.add(name);
    return name;
  }
  function expression(node, vars, roots = []) {
    const n = unwrap(node);
    const recur = arg => expression(arg, vars, roots);
    const atNode = at(n);
    const lit = value => ({ op: "lit", value, at: atNode });
    if (ts.isBigIntLiteral(n)) {
      const value = BigInt(n.text.slice(0, -1));
      check(value < 1n << 63n, n, "integer literal outside signed 64-bit range");
      return lit(value);
    }
    if (ts.isStringLiteral(n)) return lit(string(n));
    if (n.kind === ts.SyntaxKind.TrueKeyword) return lit(true);
    if (n.kind === ts.SyntaxKind.FalseKeyword) return lit(false);
    if (ts.isIdentifier(n)) {
      if (n.text === "undefined") return { op: "none", at: atNode };
      const name = binding(n);
      check(vars.includes(name), n, `external capture ${n.text}`);
      return { op: "var", name, at: atNode };
    }
    if ((ts.isPropertyAccessExpression(n) || ts.isElementAccessExpression(n)) &&
        !n.questionDotToken && ts.isIdentifier(n.expression)) {
      const op = n.expression.text;
      check(roots.includes(op), n, `external capture ${op}`);
      const field = ts.isElementAccessExpression(n) ? string(n.argumentExpression) : n.name.text;
      return { op, field, at: atNode };
    }
    if (ts.isConditionalExpression(n)) {
      return { op: "if", args: [n.condition, n.whenTrue, n.whenFalse].map(recur), at: atNode };
    }
    if (ts.isCallExpression(n)) {
      check(!n.questionDotToken && !n.typeArguments && ts.isIdentifier(n.expression),
            n, "unsupported call " + n.expression.getText(file));
      const name = binding(n.expression);
      if (name === "defaultValue") return { op: "default", args: n.arguments.map(recur), at: atNode };
      check(!vars.includes(name) && !roots.includes(name) && helpers.some(h => h.name === name),
            n, `unsupported call ${name}`);
      return { op: "call", name, args: n.arguments.map(recur), at: atNode };
    }
    if (ts.isPrefixUnaryExpression(n) && n.operator === ts.SyntaxKind.ExclamationToken)
      return { op: "not", args: [recur(n.operand)], at: atNode };
    if (ts.isBinaryExpression(n)) {
      const token = n.operatorToken.getText(file);
      const op = operators.get(token);
      check(op, n, `unsupported operator ${token}`);
      const left = recur(n.left), right = recur(n.right);
      if ((op === "=" || op === "not=") && right.op === "none") {
        const present = { op: "some?", args: [left], at: atNode };
        return op === "=" ? { op: "not", args: [present], at: atNode } : present;
      }
      const args = (op === "and" || op === "or") && left.op === op
        ? [...left.args, right] : [left, right];
      return { op, args, at: atNode };
    }
    throw Error(`${atNode}: unsupported expression ${n.getText(file)}`);
  }
  function assignments(node, vars, roots) {
    return Object.entries(object(node)).map(([field, value]) =>
      ({ field, value: expression(value, vars, roots) })).sort(by("field"));
  }
  function callback(fn, update = false, allowed = ["state", "input"]) {
    check(ts.isArrowFunction(fn) && !fn.modifiers && !fn.typeParameters, fn, "expected pure arrow");
    const roots = parameters(fn);
    check(roots.every((name, i) => name === allowed[i]), fn, "unexpected callback parameters");
    return update ? assignments(fn.body, [], roots) : expression(fn.body, [], roots);
  }

  let state, inputs, declaration;
  for (const stmt of file.statements) {
    check(!stmt.modifiers, stmt, "unsupported declaration modifier");
    if (ts.isTypeAliasDeclaration(stmt) && !stmt.typeParameters) {
      if (stmt.name.text === "State" && !state) state = fields(stmt.type);
      else if (stmt.name.text === "Input" && !inputs) {
        const variants = ts.isUnionTypeNode(stmt.type) ? stmt.type.types : [stmt.type];
        const seen = new Set();
        inputs = variants.map(t => {
          const input = fields(t, true);
          check(!seen.has(input.kind), t, "duplicate input " + input.kind);
          seen.add(input.kind);
          return input;
        }).sort(by("kind"));
      }
      else check(false, stmt, "expected State or discriminated Input");
    } else if (ts.isFunctionDeclaration(stmt)) {
      const body = stmt.body?.statements;
      check(stmt.name && !stmt.asteriskToken && !stmt.typeParameters && body?.length === 1 &&
            ts.isReturnStatement(body[0]) && body[0].expression, stmt, "expected single-return helper");
      const params = typed(stmt);
      const name = declare(binding(stmt.name), stmt.name);
      check(!["defaultValue", "undefined", "and", "or", "not", "some?"].includes(name), stmt.name,
            "reserved helper " + name);
      helpers.push({ name, params, at: at(stmt),
                     body: expression(body[0].expression, params.map(p => p.name)) });
    } else {
      check(!declaration && ts.isVariableStatement(stmt) &&
            (stmt.declarationList.flags & ts.NodeFlags.Const) &&
            stmt.declarationList.declarations.length === 1, stmt, "expected one machine constant");
      declaration = stmt.declarationList.declarations[0];
      const t = declaration.type;
      check(ts.isIdentifier(declaration.name) && declaration.initializer && t && ts.isTypeReferenceNode(t)
            && t.typeName.getText(file) === "Machine" && t.typeArguments?.length === 2
            && t.typeArguments[0].getText(file) === "State" && t.typeArguments[1].getText(file) === "Input",
            stmt, "expected Machine<State, Input>");
    }
  }
  check(state && inputs && declaration, file, "missing State, Input or machine");
  const m = object(declaration.initializer, ["name", "init", "actions", "invariants"]);
  check(ts.isArrowFunction(m.init) && !m.init.modifiers && !m.init.typeParameters, m.init, "expected initializer arrow");
  const params = typed(m.init);
  const vars = params.map(p => p.name);
  const init = object(m.init.body, ["requires", "fields"]);
  const result = {
    name: string(m.name), state, inputs, params, helpers,
    init: { at: at(m.init), requires: array(init.requires).map(n => expression(n, vars)),
            fields: assignments(init.fields, vars) },
    actions: array(m.actions).map(node => {
      const a = object(node, ["name", "input", "guard", "update"]);
      return { name: declare(string(a.name), a.name), input: string(a.input), at: at(node),
               guard: callback(a.guard), update: callback(a.update, true) };
    }),
    invariants: Object.entries(object(m.invariants)).map(([name, fn]) =>
      ({ name: declare(name, fn), expr: callback(fn, false, ["state"]), at: at(fn) })),
  };
  diagnostics(program.getSemanticDiagnostics());
  return result;
}

module.exports = capture;
if (require.main === module) {
  try {
    const tree = capture(process.argv[2]);
    process.stdout.write(JSON.stringify(tree, (_, v) => typeof v === "bigint" ? JSON.rawJSON(String(v)) : v));
  } catch (error) {
    console.error(error.message);
    process.exitCode = 1;
  }
}
