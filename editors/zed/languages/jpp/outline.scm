(method_definition
  name: [
    (identifier)
    (operator_name)
    (index_operator)
  ] @name
  parameters: (parameter_list) @context.extra) @item

(macro_definition
  name: (macro_name) @name
  parameters: (parameter_list) @context.extra) @item

(module_binding
  name: (identifier) @name) @item
