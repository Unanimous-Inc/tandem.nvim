; Text objects for Tandem buffers, read by lua/tandem/textobjects.lua.
;
; The `around` captures name the whole node; the `inside` captures name the
; parentheses-or-braces layer, and the module drops the delimiters and the
; whitespace around them so `dif` leaves a well-formed body behind.
;
; The set matches zed-tandem's languages/tdm/textobjects.scm: functions,
; classes and comments, so both editors select the same thing.

; ---- functions -----------------------------------------------------------

(function_declaration
  body: (block) @function.inside) @function.around

(method_definition
  body: (block) @function.inside) @function.around

(function_expression
  body: (block) @function.inside) @function.around

(arrow_function
  body: (block) @function.inside) @function.around

(arrow_function
  body: (expression) @function.inside) @function.around

; An extern function has no body: the declaration is the whole thing.
(extern_declaration) @function.around

; ---- classes -------------------------------------------------------------

(class_declaration
  body: (class_body) @class.inside) @class.around

(interface_declaration
  body: (interface_body) @class.inside) @class.around

(enum_declaration) @class.around

; ---- comments ------------------------------------------------------------

(line_comment) @comment.around
(block_comment) @comment.around
