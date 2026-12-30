(identifier) @variable

(comment) @comment
(boolean) @boolean

[
  (integer)
  (float)
] @number

(string) @string
(escape_sequence) @string.escape

[
  "using"
  "export"
  "where"
  "do"
  "bindword"
  (ground_keyword)
] @keyword

(infix_declaration
  directive: _ @keyword)

(infix_declaration
  associativity: (identifier) @keyword)

(infix_declaration
  operand_mode: (identifier) @keyword)

(macro_declaration
  directive: _ @keyword)

[
  "("
  ")"
  "{"
  "}"
  "["
  "]"
] @punctuation.bracket

[
  ","
  ";"
  "."
] @punctuation.delimiter

[
  "="
  "::"
  "<:"
  "..."
  (wildcard)
  (operator_name)
] @operator

(parameter
  name: (identifier) @variable.parameter)

(module_binding
  name: (identifier) @constant)

(using_statement
  path: (module_path
    (identifier) @namespace))

(member_pattern
  object: (identifier) @enum
  field: [
    (identifier)
    (field_index)
  ] @enum)

(member_expression
  field: [
    (identifier)
    (field_index)
  ] @property)

(named_argument
  name: (identifier) @property)

(infix_declaration
  word: [
    (identifier)
    (operator_name)
  ] @function)

(macro_declaration
  word: [
    (identifier)
    (operator_name)
  ] @function)

(macro_declaration
  handler: [
    (identifier)
    (operator_name)
  ] @function)

(export_statement
  [
    (identifier)
    (operator_name)
    (index_operator)
  ] @function)

(method_definition
  name: [
    (identifier)
    (operator_name)
    (index_operator)
  ] @function)

(macro_definition
  name: (macro_name) @function)

(macro_call
  macro: (macro_name) @function)

(bindword_expression
  word: [
    (identifier)
    (operator_name)
    (index_operator)
  ] @function)

(call_expression
  function: [
    (identifier)
    (operator_name)
    (index_operator)
  ] @function)

(type_annotation
  type: (identifier) @type)

(predicate_annotation
  predicate: (identifier) @type)

(where_subtype
  type: (identifier) @type
  predicate: (identifier) @type)

((identifier) @variable.special
  (#eq? @variable.special "_"))

((identifier) @type.builtin
  (#match? @type.builtin "^(u?int(8|16|32|64)|float(32|64)|bool|nothing|string|type)$"))
