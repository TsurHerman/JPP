// Tree-sitter grammar for JPP, matching the surface syntax in src/jppc.zig.

module.exports = grammar({
  name: 'jpp',

  word: $ => $.identifier,

  extras: $ => [
    /[ \t\r]+/,
    $.comment,
  ],

  externals: $ => [
    $.ground_keyword,
    $.ground_body,
    $.field_index,
    $.string_content,
  ],

  inline: $ => [
    $._terminator,
    $._top_level_item,
    $._export_target,
    $._block_item,
  ],

  rules: {
    source_file: $ => seq(
      repeat($._terminator),
      optional(seq(
        $._top_level_item,
        repeat(seq(repeat1($._terminator), $._top_level_item)),
        repeat($._terminator),
      )),
    ),

    _terminator: $ => choice($._newline, ';'),
    _newline: _ => /\n/,

    _top_level_item: $ => choice(
      $.using_statement,
      $.export_statement,
      $.infix_declaration,
      $.macro_declaration,
      $.macro_definition,
      $.module_binding,
      $.method_definition,
    ),

    using_statement: $ => seq(
      'using',
      field('path', $.module_path),
    ),

    module_path: $ => seq(
      optional('.'),
      $.identifier,
      repeat(seq('.', choice($.identifier, alias('*', $.wildcard)))),
    ),

    export_statement: $ => choice(
      seq('export', $.using_statement),
      seq(
        'export',
        $._export_target,
        repeat(seq(',', repeat($._newline), $._export_target)),
      ),
    ),

    _export_target: $ => choice(
      $.identifier,
      $.operator_name,
      alias('<:', $.operator_name),
      $.index_operator,
      alias('.', $.operator_name),
    ),

    operator_name: _ => token(/[!$%&*+\-/<>?^|~][!$%&*+\-/<=>?^|~]*|=[!$%&*+\-/<=>?^|~]+/),
    index_operator: _ => token(seq('[', ']')),
    macro_name: _ => token(/@(?:\.|[!$%&*+\-/<=>?^|~]+|[A-Za-z_][A-Za-z_0-9]*)/),

    infix_declaration: $ => seq(
      field('directive', token(prec(2, '@defineInfix'))),
      '(',
      repeat($._newline),
      field('word', choice($.identifier, $.operator_name, alias('.', $.operator_name), $.string)),
      repeat($._newline),
      ',',
      repeat($._newline),
      field('precedence', $.integer),
      repeat($._newline),
      optional(seq(
        ',',
        repeat($._newline),
        field('associativity', $.identifier),
        repeat($._newline),
        optional(seq(
          ',',
          repeat($._newline),
          field('operand_mode', $.identifier),
          repeat($._newline),
        )),
      )),
      ')',
    ),

    macro_declaration: $ => seq(
      field('directive', token(prec(2, '@macro'))),
      '(',
      repeat($._newline),
      field('word', choice($.identifier, $.operator_name, alias('.', $.operator_name), $.string)),
      repeat($._newline),
      ',',
      repeat($._newline),
      field('handler', choice($.identifier, $.operator_name, alias('.', $.operator_name))),
      repeat($._newline),
      ')',
    ),

    macro_definition: $ => seq(
      field('name', $.macro_name),
      field('parameters', $.parameter_list),
      optional(field('return_type', $.type_annotation)),
      optional(field('where', $.where_clause)),
      '=',
      repeat($._newline),
      field('body', $._expression),
    ),

    module_binding: $ => seq(
      field('name', $.identifier),
      '=',
      repeat($._newline),
      field('value', $._expression),
    ),

    method_definition: $ => seq(
      field('name', choice($.identifier, $.operator_name, alias('<:', $.operator_name), $.index_operator)),
      field('parameters', $.parameter_list),
      optional(field('return_type', $.type_annotation)),
      optional(field('where', $.where_clause)),
      '=',
      repeat($._newline),
      field('body', $._expression),
    ),

    parameter_list: $ => seq(
      '(',
      repeat($._newline),
      optional($._parameter_section),
      optional(seq(
        ';',
        repeat($._newline),
        optional($._parameter_section),
      )),
      ')',
    ),

    _parameter_section: $ => seq(
      $.parameter,
      repeat($._newline),
      repeat(seq(',', repeat($._newline), $.parameter, repeat($._newline))),
      optional(seq(',', repeat($._newline))),
    ),

    parameter: $ => choice(
      seq(
        field('name', $.identifier),
        optional(choice($.type_annotation, $.predicate_annotation)),
        optional('...'),
      ),
      seq(
        choice($.type_annotation, $.predicate_annotation),
        optional('...'),
      ),
      seq(
        field('pattern', choice($.member_pattern, $.boolean)),
        optional('...'),
      ),
    ),

    member_pattern: $ => seq(
      field('object', $.identifier),
      repeat1(seq('.', field('field', choice($.identifier, $.field_index)))),
    ),

    type_annotation: $ => seq('::', field('type', $.identifier)),
    predicate_annotation: $ => seq('<:', field('predicate', $.identifier)),

    where_clause: $ => seq(
      'where',
      repeat($._newline),
      $._where_qualifier,
      repeat(seq(',', repeat($._newline), $._where_qualifier)),
      repeat($._newline),
    ),

    _where_qualifier: $ => choice($.where_subtype, $._expression),

    where_subtype: $ => seq(
      field('type', $.identifier),
      '<:',
      field('predicate', $.identifier),
    ),

    ground: $ => seq(
      $.ground_keyword,
      token.immediate('{'),
      optional($.ground_body),
      '}',
    ),

    _expression: $ => choice($.binary_expression, $._postfix_expression),

    binary_expression: $ => prec.left(1, seq(
      field('left', $._expression),
      field('operator', choice($.operator_name, $.identifier)),
      repeat($._newline),
      field('right', $._expression),
    )),

    _postfix_expression: $ => choice(
      $.member_expression,
      $.index_expression,
      $.apply_expression,
      $.do_expression,
      $._primary_expression,
    ),

    member_expression: $ => prec.left(8, seq(
      field('object', $._postfix_expression),
      '.',
      field('field', choice($.identifier, $.field_index)),
    )),

    index_expression: $ => prec.left(8, seq(
      field('object', $._postfix_expression),
      '[',
      repeat($._newline),
      optional($._positional_entries),
      ']',
    )),

    apply_expression: $ => prec.left(8, seq(
      field('function', $._postfix_expression),
      field('arguments', $.argument_list),
    )),

    do_expression: $ => prec.left(7, seq(
      field('call', $._postfix_expression),
      'do',
      repeat($._newline),
      optional(field('parameters', $.do_parameters)),
      optional(field('where', $.where_clause)),
      field('body', $.block),
    )),

    do_parameters: $ => choice(
      seq($._parameter_section, optional(seq(';', repeat($._newline), optional($._parameter_section)))),
      seq(';', repeat($._newline), optional($._parameter_section)),
    ),

    _primary_expression: $ => choice(
      $.integer,
      $.float,
      $.string,
      $.boolean,
      $.ground,
      $.bindword_expression,
      $.macro_call,
      $.call_expression,
      $.identifier,
      $.operator_name,
      alias('<:', $.operator_name),
      $.pack_expression,
      $.block,
    ),

    bindword_expression: $ => seq(
      'bindword',
      '(',
      field('word', choice($.identifier, $.operator_name, alias('<:', $.operator_name), $.index_operator)),
      ')',
    ),

    macro_call: $ => seq(
      field('macro', $.macro_name),
      field('arguments', $.argument_list),
    ),

    call_expression: $ => prec(9, seq(
      field('function', choice($.identifier, $.operator_name, alias('<:', $.operator_name), $.index_operator)),
      field('arguments', $.argument_list),
    )),

    argument_list: $ => $._pack_contents,
    pack_expression: $ => $._pack_contents,

    _pack_contents: $ => seq(
      '(',
      repeat($._newline),
      optional($._positional_entries),
      optional(seq(';', repeat($._newline), optional($._named_entries))),
      ')',
    ),

    _positional_entries: $ => seq(
      $._positional_entry,
      repeat($._newline),
      repeat(seq(',', repeat($._newline), $._positional_entry, repeat($._newline))),
      optional(seq(',', repeat($._newline))),
    ),

    _positional_entry: $ => choice($.splat_argument, $._expression),

    _named_entries: $ => seq(
      $._named_entry,
      repeat($._newline),
      repeat(seq(',', repeat($._newline), $._named_entry, repeat($._newline))),
      optional(seq(',', repeat($._newline))),
    ),

    _named_entry: $ => choice($.named_argument, $.splat_argument),

    splat_argument: $ => seq(field('value', $._expression), '...'),

    named_argument: $ => seq(
      field('name', $.identifier),
      '=',
      repeat($._newline),
      field('value', $._expression),
    ),

    block: $ => seq(
      '{',
      repeat($._terminator),
      optional(seq(
        $._block_item,
        repeat(seq(repeat1($._terminator), $._block_item)),
        repeat($._terminator),
      )),
      '}',
    ),

    _block_item: $ => choice($.local_binding, $._expression),

    local_binding: $ => seq(
      field('name', $.identifier),
      '=',
      repeat($._newline),
      field('value', $._expression),
    ),

    boolean: _ => choice('true', 'false'),
    float: _ => /[0-9]+\.[0-9]+/,
    integer: _ => /[0-9]+/,

    string: $ => seq(
      '"',
      repeat(choice($.escape_sequence, $.string_content)),
      token.immediate('"'),
    ),

    escape_sequence: _ => token.immediate(/\\x[0-9A-Fa-f]{2}|\\./),
    identifier: _ => /[A-Za-z_][A-Za-z_0-9]*/,
    comment: _ => token(seq('#', /[^\n]*/)),
  },
});
