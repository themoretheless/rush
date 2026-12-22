// Enter just after the opening quote. The escape and the following
// byte both belong to the raw spelling. Only an unescaped quote ends it.
// Each reader checks its own input and output bound before accessing a
// byte. Span-only readers do not need to store a copy of the escape.
1:  lex_string_read
    lex_string_end LEX_QUOTE, 5f
    lex_string_plain LEX_ESCAPE, 2f
    lex_string_save
    lex_string_read
2:  lex_string_append
    lex_string_repeat 1b
5:
