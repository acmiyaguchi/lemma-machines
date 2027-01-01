// Read a typed declaration as surface forms without loading it as JavaScript.
// Python rewrites the forms by the rules it applies to Hy (lemma/elaborate.py),
// so this file knows TypeScript's syntax and nothing about their meaning.
"use strict";
const path = require("node:path");
const ts = require("typescript");

const operators = new Map([
  ["&&", "and"], ["||", "or"], ["===", "="], ["!==", "not="],
  ...["*", "+", "-", "<", ">", "<=", ">="].map(op => [op, op]),
]);
// Library functions that name an operation directly, in machine.d.ts order.
const operations = new Map(["at", "put", "push", "remove", "length", "count", "min", "max"]
  .map(name => [name, name]).concat([["defaultValue", "default"]]));
const library = new Set([...operations.keys(), "each", "every", "some", "first", "find", "fill",
                         "repeat", "undefined"]);
const reserved = new Set(["and", "or", "not", "some?", "default", "let", "for", "if"]);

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

  // ----- Surface forms, as in lemma/forms.py
  const lit = (value, n) => ({ k: "lit", value, at: at(n) });
  const sym = (parts, n) => ({ k: "sym", parts, at: at(n) });
  const vec = (items, n) => ({ k: "vec", items, at: at(n) });
  const rec = (entries, n) => ({ k: "rec", entries, at: at(n) });
  const call = (op, items, n) => ({ k: "call", items: [sym([op], n), ...items], at: at(n) });
  const isCall = (form, op) => form.k === "call" && form.items[0].parts[0] === op;

  // ----- Types
  const aliases = new Map();
  function type(node, seen = []) {
    if (ts.isParenthesizedTypeNode(node)) return type(node.type, seen);
    if (node.kind === ts.SyntaxKind.BigIntKeyword) return sym(["int"], node);
    if (node.kind === ts.SyntaxKind.BooleanKeyword) return sym(["bool"], node);
    if (node.kind === ts.SyntaxKind.StringKeyword) return sym(["str"], node);
    if (ts.isLiteralTypeNode(node)) return call("enum", [lit(string(node.literal), node)], node);
    if (ts.isUnionTypeNode(node)) {
      const some = node.types.filter(t => t.kind !== ts.SyntaxKind.UndefinedKeyword);
      if (some.length < node.types.length) {
        check(some.length, node, "expected a type beside undefined");
        return call("option", [some.length === 1 ? type(some[0], seen) : union(some, node, seen)], node);
      }
      return union(some, node, seen);
    }
    if (ts.isTypeLiteralNode(node)) return fields(node, seen);
    check(ts.isTypeReferenceNode(node) && ts.isIdentifier(node.typeName), node,
          "expected bigint, boolean, string, a union of strings, a record or a queue");
    const name = node.typeName.text, args = node.typeArguments ?? [];
    if (aliases.has(name) && !args.length) {
      check(!seen.includes(name), node, "recursive type " + name);
      return type(aliases.get(name), [...seen, name]);
    }
    if (name === "Queue" && args.length === 1) return call("queue", [type(args[0], seen)], node);
    if (name === "Record" && args.length === 2) {
      const keys = type(args[0], seen);
      check(isCall(keys, "enum"), args[0], "expected a union of strings as names");
      return call("array", [keys, type(args[1], seen)], node);
    }
    if (name === "FixedArray" && args.length === 2) {
      const [n] = args;
      if (ts.isTypeQueryNode(n) && ts.isIdentifier(n.exprName))
        return call("array", [sym([binding(n.exprName)], n), type(args[1], seen)], node);
      check(ts.isLiteralTypeNode(n) && ts.isBigIntLiteral(n.literal), n, "expected a bigint size");
      return call("array", [lit(BigInt(n.literal.text.slice(0, -1)), n), type(args[1], seen)], node);
    }
    check(false, node, "unsupported type " + name);
  }
  function union(types, node, seen) {
    const values = types.flatMap(t => {
      const form = type(t, seen);
      check(isCall(form, "enum"), t, "expected enum literal");
      return form.items.slice(1);
    });
    return call("enum", values, node);
  }
  function optional(p, seen) {
    const t = type(p.type, seen);
    return p.questionToken ? call("option", [t], p) : t;
  }
  function fields(node, seen = [], tag = false) {
    check(ts.isTypeLiteralNode(node), node, "expected record type");
    const entries = [], names = new Set(tag ? [] : ["type"]);
    let kind;
    for (const p of node.members) {
      check(ts.isPropertySignature(p) && p.type, p, "expected typed field");
      const name = key(p.name);
      check(name && !names.has(name), p, "duplicate or reserved field " + name);
      names.add(name);
      if (tag && name === "type") {
        check(!p.questionToken && ts.isLiteralTypeNode(p.type), p, "expected literal input tag");
        kind = lit(string(p.type.literal), p);
      } else {
        entries.push([name, optional(p, seen)]);
      }
    }
    if (!tag) return rec(entries, node);
    check(kind, node, "missing input tag");
    return [kind, rec(entries, node)];
  }
  function tagged(node, op) {
    const types = ts.isUnionTypeNode(node) ? node.types : [node];
    return types.map(t => call(op, fields(t, [], true), t));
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
    const names = parameters(fn, true);
    const items = fn.parameters.flatMap((p, i) => {
      check(p.type, p, "missing parameter type");
      return [sym([names[i]], p), optional(p)];
    });
    return { names, items: vec(items, fn) };
  }

  // ----- Expressions. scope lists the names an expression may use.
  function unwrap(n) {
    while (ts.isParenthesizedExpression(n)) n = n.expression;
    return n;
  }
  function object(node, required, extra = []) {
    const n = unwrap(node);
    check(ts.isObjectLiteralExpression(n), n, "expected record literal");
    const result = Object.create(null);
    const known = required && [...required, ...extra];
    for (const p of n.properties) {
      const short = ts.isShorthandPropertyAssignment(p);
      check(short || ts.isPropertyAssignment(p) && (ts.isIdentifier(p.name) || ts.isStringLiteral(p.name)),
            p, "expected named property");
      const key = p.name.text;
      check(!Object.hasOwn(result, key) && (!known || known.includes(key)), p, `unexpected property ${key}`);
      result[key] = short ? p.name : p.initializer;
    }
    for (const k of required ?? []) check(Object.hasOwn(result, k), n, `missing ${k}`);
    return result;
  }
  function array(n) {
    check(ts.isArrayLiteralExpression(n), n, "expected array literal");
    return n.elements;
  }
  function arrow(fn, count) {
    check(ts.isArrowFunction(fn) && !fn.modifiers && !fn.typeParameters, fn, "expected pure arrow");
    const names = parameters(fn);
    check(count === undefined || names.length === count, fn, `expected ${count} parameter`);
    return names;
  }
  // [low, high], body, and an optional condition on the index.
  function range(n, scope) {
    const [bounds, body, where, more] = n.arguments;
    check(body && !more, n, "expected a range, a function and an optional condition");
    const ends = array(bounds);
    check(ends.length === 2, bounds, "expected [low, high]");
    const [name] = arrow(body, 1);
    const inner = [...scope, name];
    const items = [sym([name], body.parameters[0]), ...ends.map(e => expression(e, scope))];
    if (where) {
      const [other] = arrow(where, 1);
      check(other === name, where, "expected the same index name");
      items.push(lit("when", where), expression(where.body, inner));
    }
    return { range: vec(items, bounds), body, inner };
  }
  function block(body, scope, result) {
    // const declarations followed by one return become a let.
    if (!ts.isBlock(body)) return result(body, scope);
    const statements = [...body.statements], last = statements.pop();
    check(last && ts.isReturnStatement(last), body, "expected constants and one return");
    const bindings = [];
    for (const s of statements) {
      check(ts.isVariableStatement(s) && (s.declarationList.flags & ts.NodeFlags.Const), s,
            "expected constants and one return");
      for (const d of s.declarationList.declarations) {
        check(ts.isIdentifier(d.name) && d.initializer, d, "expected a named constant");
        const name = binding(d.name);
        bindings.push(sym([name], d), expression(d.initializer, scope));
        scope = [...scope, name];
      }
    }
    const value = last.expression ? result(last.expression, scope) : result(last, scope);
    return bindings.length ? { let: vec(bindings, body), value, node: body } : value;
  }
  // A let around an expression, or around the actions of a tree.
  const closed = x => x.let ? call("let", [x.let, ...[x.value].flat()], x.node) : x;
  const inner = (body, scope) => closed(block(body, scope, expression));

  function expression(node, scope) {
    const n = unwrap(node);
    const recur = arg => expression(arg, scope);
    if (ts.isBigIntLiteral(n)) {
      const value = BigInt(n.text.slice(0, -1));
      check(value < 1n << 63n, n, "integer literal outside signed 64-bit range");
      return lit(value, n);
    }
    if (ts.isStringLiteral(n) || ts.isNoSubstitutionTemplateLiteral(n)) return lit(n.text, n);
    if (n.kind === ts.SyntaxKind.TrueKeyword) return lit(true, n);
    if (n.kind === ts.SyntaxKind.FalseKeyword) return lit(false, n);
    if (ts.isIdentifier(n)) {
      if (n.text === "undefined") return sym(["nil"], n);
      const name = binding(n);
      check(scope.includes(name), n, `external capture ${n.text}`);
      return sym([name], n);
    }
    if ((ts.isPropertyAccessExpression(n) || ts.isElementAccessExpression(n)) && !n.questionDotToken) {
      const field = ts.isElementAccessExpression(n) ? string(n.argumentExpression) : n.name.text;
      const base = unwrap(n.expression);
      check(ts.isIdentifier(base) || ts.isPropertyAccessExpression(base) || ts.isElementAccessExpression(base),
            n, "name a value with const before reading its field");
      return sym([...recur(base).parts, field], n);
    }
    if (ts.isArrayLiteralExpression(n)) {
      check(!n.elements.length, n, "[] is an empty queue; use push or each to add values");
      return vec([], n);
    }
    if (ts.isObjectLiteralExpression(n))
      return rec(Object.entries(object(n)).map(([k, v]) => [k, recur(v)]), n);
    if (ts.isConditionalExpression(n))
      return call("if", [n.condition, n.whenTrue, n.whenFalse].map(recur), n);
    if (ts.isCallExpression(n)) return application(n, scope);
    if (ts.isPrefixUnaryExpression(n) && n.operator === ts.SyntaxKind.ExclamationToken)
      return call("not", [recur(n.operand)], n);
    if (ts.isPrefixUnaryExpression(n) && n.operator === ts.SyntaxKind.MinusToken && ts.isBigIntLiteral(n.operand))
      return lit(-BigInt(n.operand.text.slice(0, -1)), n);
    if (ts.isBinaryExpression(n)) {
      const token = n.operatorToken.getText(file);
      const op = operators.get(token);
      check(op, n, `unsupported operator ${token}`);
      const left = recur(n.left), right = recur(n.right);
      if ((op === "=" || op === "not=") && right.k === "sym" && right.parts[0] === "nil") {
        const present = call("some?", [left], n);
        return op === "=" ? call("not", [present], n) : present;
      }
      if (op !== "and" && op !== "or") return call(op, [left, right], n);
      // a && b && c is one conjunction, and every(...) contributes its elements to it.
      const operands = x => isCall(x, op) ? x.items.slice(1) : [x];
      const loop = x => isCall(x, op) && x.items.length === 2 ? x.items.slice(1) : [x];
      return call(op, [...operands(left), ...loop(right)], n);
    }
    throw Error(`${at(n)}: unsupported expression ${n.getText(file)}`);
  }
  function application(n, scope) {
    check(!n.questionDotToken && !n.typeArguments && ts.isIdentifier(n.expression),
          n, "unsupported call " + n.expression.getText(file));
    const text = n.expression.text;
    const args = [...n.arguments];
    if (!helpers.has(binding(n.expression)) && library.has(text) && !scope.includes(text)) {
      if (operations.has(text)) return call(operations.get(text), args.map(a => expression(a, scope)), n);
      if (text === "fill") {
        check(args.length === 1, n, "fill takes one value");
        return expression(args[0], scope);
      }
      if (text === "find") {
        check(args.length === 2, n, "find takes a queue and a condition");
        const [name] = arrow(args[1], 1);
        return call("find", [vec([sym([name], args[1]), expression(args[0], scope)], n),
                             inner(args[1].body, [...scope, name])], n);
      }
      if (text === "first") {
        const [bounds, body, fallback, where] = args;
        check(fallback, n, "first takes a range, a condition and a fallback");
        const r = range({ ...n, arguments: where ? [bounds, body, where] : [bounds, body] }, scope);
        return call("first", [r.range, inner(r.body.body, r.inner), expression(fallback, scope)], n);
      }
      const r = range(n, scope);
      check(text !== "repeat", n, "use each, every or some inside an expression");
      const loop = call("for", [r.range, inner(r.body.body, r.inner)], n);
      return text === "each" ? loop : call(text === "every" ? "and" : "or", [loop], n);
    }
    const name = binding(n.expression);
    check(!scope.includes(name) && helpers.has(name), n, `unsupported call ${name}`);
    return call(name, args.map(a => expression(a, scope)), n);
  }

  // ----- Declarations
  const helpers = new Set();
  const constants = [];
  // These declarations share a namespace. Diagnose a collision at the second
  // source spelling, including conflicts across different kinds.
  const declarations = new Set();
  function declare(name, node) {
    check(name && !declarations.has(name), node, "duplicate or empty declaration " + name);
    declarations.add(name);
    return name;
  }
  function label(node, scope, unique = false) {
    // A generated name needs a cast to the union it belongs to.
    const n = ts.isAsExpression(unwrap(node)) ? unwrap(unwrap(node).expression) : unwrap(node);
    if (!ts.isTemplateExpression(n)) {
      const name = ts.isNoSubstitutionTemplateLiteral(n) ? n.text : string(n);
      return { k: "text", items: [lit(unique ? declare(name, n) : name, n)], at: at(n) };
    }
    const items = [lit(n.head.text, n)];
    for (const span of n.templateSpans)
      items.push(expression(span.expression, scope), lit(span.literal.text, span));
    return { k: "text", items, at: at(n) };
  }
  function callback(fn, allowed = ["state", "input"]) {
    const names = arrow(fn);
    check(names.every((name, i) => name === allowed[i]), fn, "unexpected callback parameters");
    return [...constants, ...names];
  }
  const isUndefined = n => ts.isIdentifier(n) && n.text === "undefined";
  const isRepeat = n => ts.isCallExpression(n) && ts.isIdentifier(n.expression) && n.expression.text === "repeat";

  // A list whose elements may be conditional, repeated, nested or absent.
  function many(node, scope, visit, choose) {
    const n = unwrap(node);
    if (isUndefined(n)) return [];
    if (ts.isArrayLiteralExpression(n)) return n.elements.flatMap(e => many(e, scope, visit, choose));
    if (isRepeat(n)) {
      const r = range(n, scope);
      const body = block(r.body.body, r.inner, (b, s) => many(b, s, visit, choose));
      const forms = body.let ? [closed(body)] : body;
      return forms.length ? [call("for", [r.range, ...forms], n)] : [];
    }
    if (ts.isConditionalExpression(n)) {
      check(choose, n, "a choice belongs inside decide or emit");
      return choose(n, scope);
    }
    return [visit(n, scope)];
  }
  function emission(node, scope) {
    const { type: kind, ...fields } = object(node, undefined);
    check(kind, node, "missing output tag");
    return call("emit", [lit(string(kind), node),
      rec(Object.entries(fields).map(([k, v]) => [k, expression(v, scope)]), node)], node);
  }
  function emissions(node, scope) {
    return many(node, scope, emission, (n, s) => {
      const test = expression(n.condition, s);
      const yes = emissions(n.whenTrue, s), no = emissions(n.whenFalse, s);
      return [...(yes.length ? [call("when", [test, ...yes], n)] : []),
              ...(no.length ? [call("when", [call("not", [test], n), ...no], n)] : [])];
    });
  }
  // The actions of a decision. A chain of conditions becomes one choose.
  function tree(node, scope) {
    const one = (n, s) => {
      const a = object(n, ["name", "update"], ["guard", "emit"]);
      return call("action", [label(a.name, s, true), ...(a.guard ? [expression(a.guard, s)] : []),
        expressionRecord(a.update, s), ...(a.emit ? emissions(a.emit, s) : [])], n);
    };
    const group = (forms, n) => forms.length === 1 ? forms[0]
      // Any number of actions, including none, as the one body of a branch.
      : call("for", [vec([sym(["branch"], n), lit(1n, n), lit(forms.length ? 1n : 0n, n)], n),
                     ...(forms.length ? forms : [sym(["none"], n)])], n);
    return many(node, scope, one, (n, s) => {
      const items = [];
      let rest = n;
      for (; ts.isConditionalExpression(rest); rest = unwrap(rest.whenFalse))
        items.push(expression(rest.condition, s), group(tree(rest.whenTrue, s), rest));
      const last = tree(rest, s);
      if (last.length) items.push(lit("else", rest), group(last, rest));
      return [call("choose", items, n)];
    });
  }
  function expressionRecord(node, scope) {
    return rec(Object.entries(object(node)).map(([k, v]) => [k, expression(v, scope)]), unwrap(node));
  }
  function rule(node, scope) {
    const n = unwrap(node);
    const a = object(n, ["input"], ["name", "guard", "update", "emit", "decide"]);
    const kind = label(a.input, scope);
    const body = (fn, visit) => {
      const names = callback(fn);
      return visit(fn.body, [...scope, ...names]);
    };
    if (a.decide) {
      check(!a.name && !a.guard && !a.update && !a.emit, n, "decide replaces name, guard, update and emit");
      const actions = body(a.decide, (b, s) => {
        const forms = block(b, s, tree);
        return forms.let ? [closed(forms)] : forms;
      });
      check(actions.length, n, "decide needs an action");
      return call("on", [kind, lit(true, n), ...actions], n);
    }
    for (const k of ["name", "guard", "update"]) check(a[k], n, `missing ${k}`);
    return call("action", [label(a.name, scope, true), kind, body(a.guard, inner),
      body(a.update, expressionRecord), ...(a.emit ? body(a.emit, emissions) : [])], n);
  }

  const statements = [];
  // Whatever follows the machine belongs to its checking block, if it has one.
  const isTyped = (stmt, name) => ts.isVariableStatement(stmt) && stmt.declarationList.declarations.some(d =>
    d.type && ts.isTypeReferenceNode(d.type) && d.type.typeName.getText(file) === name);
  const hasBlock = file.statements.some(s => isTyped(s, "Checking"));
  const extra = [];
  let state, inputs, declaration, checking, checkState, checkInputs, outputs = false;
  const add = form => (hasBlock && declaration ? extra : statements).push(form);
  for (const stmt of file.statements)
    if (ts.isTypeAliasDeclaration(stmt) && !["State", "Input", "Output", ...(hasBlock ? ["CheckState", "CheckInput"] : [])].includes(stmt.name.text)) {
      check(!stmt.modifiers && !stmt.typeParameters, stmt, "unsupported type declaration");
      aliases.set(stmt.name.text, stmt.type);
    }
  for (const stmt of file.statements) {
    check(!stmt.modifiers, stmt, "unsupported declaration modifier");
    if (ts.isTypeAliasDeclaration(stmt) && !stmt.typeParameters) {
      const name = stmt.name.text;
      if (name === "State" && !state) state = [call("state", [fields(stmt.type)], stmt)];
      else if (name === "Input" && !inputs) inputs = tagged(stmt.type, "input");
      else if (name === "Output" && !outputs) {
        outputs = true;
        statements.push(...tagged(stmt.type, "output"));
      } else if (hasBlock && name === "CheckState" && !checkState)
        checkState = [call("state", [fields(stmt.type)], stmt)];
      else if (hasBlock && name === "CheckInput" && !checkInputs) checkInputs = tagged(stmt.type, "input");
      else check(aliases.has(name), stmt, "duplicate " + name);
    } else if (ts.isFunctionDeclaration(stmt)) {
      check(stmt.name && !stmt.asteriskToken && !stmt.typeParameters && stmt.body, stmt, "expected helper");
      const params = typed(stmt);
      const name = declare(binding(stmt.name), stmt.name);
      check(!reserved.has(name) && !library.has(stmt.name.text), stmt.name, "reserved helper " + name);
      add(call("defn", [sym([name], stmt.name), params.items,
        inner(stmt.body, [...constants.filter(c => !params.names.includes(c)), ...params.names])], stmt));
      helpers.add(name);
    } else {
      check(ts.isVariableStatement(stmt) && (stmt.declarationList.flags & ts.NodeFlags.Const) &&
            stmt.declarationList.declarations.length === 1, stmt, "expected one machine constant");
      const d = stmt.declarationList.declarations[0];
      check(ts.isIdentifier(d.name) && d.initializer, stmt, "expected a named constant");
      if (!d.type) {
        const name = binding(d.name);
        add(call("const", [sym([name], d), expression(d.initializer, constants)], stmt));
        constants.push(name);
        continue;
      }
      if (isTyped(stmt, "Checking")) {
        check(declaration && !checking, stmt, "expected one checking block after the machine");
        checking = d;
        const names = ["State", "Input", ...(checkState || checkInputs ? ["CheckState"] : []),
                       ...(checkInputs ? ["CheckInput"] : [])];
        check(!checkInputs || checkState, stmt, "CheckInput needs CheckState");
        check(d.type.typeArguments?.map(t => t.getText(file)).join() === names.join(),
              stmt, `expected Checking<${names.join(", ")}>`);
        continue;
      }
      check(!declaration, stmt, "expected one machine constant");
      declaration = d;
      const names = ["State", "Input", ...(outputs ? ["Output"] : [])];
      check(ts.isTypeReferenceNode(d.type) && d.type.typeName.getText(file) === "Machine"
            && d.type.typeArguments?.map(t => t.getText(file)).join() === names.join(),
            stmt, `expected Machine<${names.join(", ")}>`);
    }
  }
  check(state && inputs && declaration, file, "missing State, Input or machine");
  const m = object(declaration.initializer, ["name", "init", "actions", "invariants"]);
  check(ts.isArrowFunction(m.init) && !m.init.modifiers && !m.init.typeParameters, m.init, "expected initializer arrow");
  const params = typed(m.init);
  const scope = [...constants.filter(c => !params.names.includes(c)), ...params.names];
  const init = object(m.init.body, ["requires", "fields"]);
  statements.push(...state, ...inputs);
  statements.push(call("init", [params.items,
    ...array(init.requires).map(n => call("requires", [expression(n, scope)], n)),
    expressionRecord(init.fields, scope)], m.init));
  statements.push(...many(m.actions, constants, rule));
  const invariant = (name, fn) =>
    call("invariant", [sym([declare(name, fn)], fn), inner(fn.body, callback(fn, ["state"]))], fn);
  for (const [name, fn] of Object.entries(object(m.invariants))) statements.push(invariant(name, fn));
  // The block's own statements, in the order of the Checking type.
  function promises(node) {
    const c = object(node, [], ["init", "assume", "track", "actions", "invariants"]);
    const about = (list, op, key, visit) => !list ? [] : many(list, constants, (n, scope) => {
      const a = object(n, ["input", key]);
      return call(op, [label(a.input, scope), visit(a[key].body, [...scope, ...callback(a[key])])], n);
    });
    const forms = [...(checkState ?? []), ...(checkInputs ?? [])];
    if (c.init) {
      // Its parameters are the machine's, so repeating them must change nothing.
      check(ts.isArrowFunction(c.init) && !c.init.modifiers && !c.init.typeParameters, c.init, "expected initializer arrow");
      const same = typed(c.init), bare = x => JSON.stringify(x, (k, v) => k === "at" ? undefined : v);
      check(bare(same.items.items) === bare(params.items.items.slice(0, same.items.items.length)), c.init,
            "expected the parameters of the machine");
      const own = object(c.init.body, ["requires", "fields"]);
      const names = [...constants.filter(x => !same.names.includes(x)), ...same.names];
      forms.push(call("init", [...array(own.requires).map(n => call("requires", [expression(n, names)], n)),
                               expressionRecord(own.fields, names)], c.init));
    }
    forms.push(...about(c.assume, "assume", "holds", inner), ...about(c.track, "track", "update", expressionRecord));
    if (c.actions) forms.push(...many(c.actions, constants, rule));
    for (const [name, fn] of Object.entries(c.invariants ? object(c.invariants) : {}))
      forms.push(invariant(name, fn));
    return forms;
  }
  if (checking) statements.push(call("checking", [...extra, ...promises(checking.initializer)], checking));
  const result = { name: string(m.name), at: at(m.name), statements };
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
