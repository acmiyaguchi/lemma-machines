// Inspect a typed declaration without loading it as JavaScript. The portable
// normalizer checks the resulting tree and inserts explicit option nodes.
"use strict";
const path = require("node:path");
const ts = require("typescript");

const operators = new Map([
  ["&&", "and"], ["||", "or"], ["===", "="], ["!==", "not="],
  ...["+", "-", "<", ">", "<=", ">="].map(op => [op, op]),
]);
const by = key => (a, b) => Buffer.compare(Buffer.from(a[key]), Buffer.from(b[key]));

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
    return node.text;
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
    return { kind: "enum", values: [...new Set(values)].sort((a, b) => Buffer.compare(Buffer.from(a), Buffer.from(b))) };
  }
  function fields(node, variant = false) {
    check(ts.isTypeLiteralNode(node), node, "expected record type");
    const fields = [];
    let kind;
    for (const p of node.members) {
      check(ts.isPropertySignature(p) && ts.isIdentifier(p.name) && p.type, p, "expected typed field");
      const name = p.name.text;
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
  function parameters(fn) {
    return fn.parameters.map(p => {
      check(ts.isIdentifier(p.name) && !p.initializer && !p.dotDotDotToken &&
            !p.questionToken && p.name.text !== "undefined", p, "expected plain parameter");
      return p.name.text;
    });
  }
  function typed(fn) {
    return parameters(fn).map((name, i) => {
      const p = fn.parameters[i];
      check(p.type, p, "missing parameter type");
      return { name, type: type(p.type) };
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
      check(vars.includes(n.text), n, `external capture ${n.text}`);
      return { op: "var", name: n.text, at: atNode };
    }
    if (ts.isPropertyAccessExpression(n) && !n.questionDotToken && ts.isIdentifier(n.expression)) {
      const op = n.expression.text;
      check(roots.includes(op), n, `external capture ${op}`);
      return { op, field: n.name.text, at: atNode };
    }
    if (ts.isCallExpression(n)) {
      const name = n.expression.getText(file);
      check(!n.questionDotToken && !n.typeArguments && ts.isIdentifier(n.expression) &&
            !vars.includes(name) && !roots.includes(name) && helpers.some(h => h.name === name),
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
      else if (stmt.name.text === "Input" && !inputs && ts.isUnionTypeNode(stmt.type))
        inputs = stmt.type.types.map(t => fields(t, true)).sort(by("kind"));
      else check(false, stmt, "expected State or discriminated Input");
    } else if (ts.isFunctionDeclaration(stmt)) {
      const body = stmt.body?.statements;
      check(stmt.name && !stmt.asteriskToken && !stmt.typeParameters && body?.length === 1 &&
            ts.isReturnStatement(body[0]) && body[0].expression, stmt, "expected single-return helper");
      const params = typed(stmt);
      helpers.push({ name: stmt.name.text, params, at: at(stmt),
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
      return { name: string(a.name), input: string(a.input), at: at(node),
               guard: callback(a.guard), update: callback(a.update, true) };
    }),
    invariants: Object.entries(object(m.invariants)).map(([name, fn]) =>
      ({ name, expr: callback(fn, false, ["state"]), at: at(fn) })),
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
