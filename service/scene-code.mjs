import { parse } from 'acorn';
import { ServiceError } from './contract.mjs';

const parameters = ['beat', 'elapsed', 'incoming', 'anchorY', 'previousAnchorY'];
const geometry = ['x', 'y', 'width', 'height', 'radius'];
const operators = new Set(['+', '-', '*', '/', '%', '**', '<', '<=', '>', '>=', '===', '!==', '&&', '||']);
const mathFunctions = new Set(['abs', 'ceil', 'cos', 'exp', 'floor', 'max', 'min', 'pow', 'round', 'sin', 'sqrt']);

function invalid() {
  return new ServiceError(422, 'invalid_scene', 'Claude returned drawing code outside the supported scene format.', true);
}

function mathMember(node, names) {
  return node.type === 'MemberExpression' && !node.computed && !node.optional &&
    node.object.type === 'Identifier' && node.object.name === 'Math' &&
    node.property.type === 'Identifier' && names.has(node.property.name);
}

const mathConstants = new Set(['PI']);
const motionFields = ['x', 'y', 'sx', 'sy', 'turn', 'alpha', 'reveal', 'pinX', 'pinY', 'tilt'];
const functions = {
  motion: { args: ['t'], fields: motionFields },
  deform: { args: ['t', 'u', 'x', 'y'], fields: ['x', 'y'] },
  handoff: { args: ['t'], fields: ['x', 'y', 'sx', 'sy', 'turn'] },
};

function numericExpression(node, scope) {
  if (!node) return false;
  switch (node.type) {
    case 'Literal': return typeof node.value === 'number' && Number.isFinite(node.value);
    case 'Identifier': return scope.has(node.name);
    case 'UnaryExpression': return ['+', '-', '!'].includes(node.operator) && numericExpression(node.argument, scope);
    case 'BinaryExpression':
    case 'LogicalExpression':
      return operators.has(node.operator) && numericExpression(node.left, scope) && numericExpression(node.right, scope);
    case 'ConditionalExpression':
      return [node.test, node.consequent, node.alternate].every(expression => numericExpression(expression, scope));
    case 'MemberExpression': return mathMember(node, mathConstants);
    case 'CallExpression':
      return !node.optional && mathMember(node.callee, mathFunctions) && node.arguments.length > 0 &&
        node.arguments.length <= 8 && node.arguments.every(expression => numericExpression(expression, scope));
    default: return false;
  }
}

export function validateSceneCode(source) {
  if (typeof source !== 'string' || Buffer.byteLength(source) > 8192 || /<\/script/i.test(source)) throw invalid();
  try {
    const { body } = parse(source, { ecmaVersion: 2024, sourceType: 'module' });
    const [fn] = body;
    if (body.length !== 1 || fn.type !== 'FunctionDeclaration' || fn.id.name !== 'accentAt' || fn.async || fn.generator ||
        fn.params.length !== parameters.length || fn.params.some((p, index) => p.type !== 'Identifier' || p.name !== parameters[index])) {
      throw invalid();
    }
    const statements = fn.body.body;
    const result = statements.at(-1);
    if (statements.length > 24 || result?.type !== 'ReturnStatement' || result.argument?.type !== 'ObjectExpression') throw invalid();
    const scope = new Set(parameters);
    for (const statement of statements.slice(0, -1)) {
      if (statement.type !== 'VariableDeclaration' || statement.kind !== 'const' || statement.declarations.length !== 1) throw invalid();
      const [{ id, init }] = statement.declarations;
      if (id.type !== 'Identifier' || id.name === 'Math' || scope.has(id.name) || !numericExpression(init, scope)) throw invalid();
      scope.add(id.name);
    }
    const keys = new Set(geometry);
    for (const property of result.argument.properties) {
      if (property.type !== 'Property' || property.kind !== 'init' || property.method || property.computed ||
          property.key.type !== 'Identifier' || !keys.delete(property.key.name) || !numericExpression(property.value, scope)) throw invalid();
    }
    if (keys.size > 0) throw invalid();
    return source;
  } catch {
    throw invalid();
  }
}

// Generated expressions operate on numbers only. The renderer supplies all drawing and state.
export function validateMotionFunction(source, name) {
  if (source === '') return null;
  const { args, fields } = functions[name];
  const failure = () => new ServiceError(422, 'invalid_motion_plan',
    `Invalid ${name} function. Use the specified arguments, numeric const expressions, and supported return fields.`, true);
  if (typeof source !== 'string' || Buffer.byteLength(source) > 4096 || /<\/script|<!--|-->/iu.test(source)) throw failure();
  try {
    const { body } = parse(source, { ecmaVersion: 2024, sourceType: 'module' });
    const [fn] = body;
    if (body.length !== 1 || fn.type !== 'FunctionDeclaration' || fn.id.name !== name || fn.async || fn.generator ||
        fn.params.length !== args.length || fn.params.some((p, i) => p.type !== 'Identifier' || p.name !== args[i])) throw failure();
    const statements = fn.body.body;
    const result = statements.at(-1);
    if (statements.length > 20 || result?.type !== 'ReturnStatement' || result.argument?.type !== 'ObjectExpression') throw failure();
    const scope = new Set(args);
    for (const statement of statements.slice(0, -1)) {
      if (statement.type !== 'VariableDeclaration' || statement.kind !== 'const' || statement.declarations.length !== 1) throw failure();
      const [{ id, init }] = statement.declarations;
      if (id.type !== 'Identifier' || id.name === 'Math' || scope.has(id.name) || !numericExpression(init, scope)) throw failure();
      scope.add(id.name);
    }
    const keys = new Set(fields);
    if (result.argument.properties.length === 0) throw failure();
    for (const property of result.argument.properties) {
      if (property.type !== 'Property' || property.kind !== 'init' || property.method || property.computed ||
          property.key.type !== 'Identifier' || !keys.delete(property.key.name) || !numericExpression(property.value, scope)) throw failure();
    }
    return source.trim();
  } catch {
    throw failure();
  }
}
