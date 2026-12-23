// Kinds of tokens. Value: names their number, integers their value, texts the number of the literal
fn TK_END() -> int { return 0 }
fn TK_NAME() -> int { return 1 }
fn TK_INT() -> int { return 2 }       // value; TK_BIG follows the same rules but needs the unsigned range
fn TK_BIG() -> int { return 3 }
fn TK_FLOAT() -> int { return 4 }     // literal number of the pair (bits as f64, bits as f32) in src.fl
fn TK_CHAR() -> int { return 5 }
fn TK_STR() -> int { return 6 }       // literal number: src.ls (start), src.ln (bytes)
fn TK_BYTES() -> int { return 7 }
fn TK_FOPEN() -> int { return 8 }     // f"   then TK_FTEXT and { expression [TK_FSPEC] } in turn, then TK_FCLOSE
fn TK_FTEXT() -> int { return 9 }
fn TK_FBEGIN() -> int { return 10 }   // { inside a text
fn TK_FSPEC() -> int { return 11 }    // literal number of the text after the colon
fn TK_FEND() -> int { return 12 }     // }
fn TK_FCLOSE() -> int { return 13 }
fn TK_DOC() -> int { return 14 }      // one or more lines of ///
fn TK_SUFFIX() -> int { return 15 }   // name glued to a number: 1u8
fn TK_LIFE() -> int { return 16 }     // 'a of Rust
fn TK_BAD() -> int { return 17 }      // reported already

// Hard keywords
fn KW_FN() -> int { return 20 }
fn KW_LET() -> int { return 21 }
fn KW_MUT() -> int { return 22 }
fn KW_CONST() -> int { return 23 }
fn KW_STATIC() -> int { return 24 }
fn KW_STRUCT() -> int { return 25 }
fn KW_ENUM() -> int { return 26 }
fn KW_TRAIT() -> int { return 27 }
fn KW_IMPL() -> int { return 28 }
fn KW_IF() -> int { return 29 }
fn KW_ELSE() -> int { return 30 }
fn KW_MATCH() -> int { return 31 }
fn KW_FOR() -> int { return 32 }
fn KW_IN() -> int { return 33 }
fn KW_WHILE() -> int { return 34 }
fn KW_LOOP() -> int { return 35 }
fn KW_BREAK() -> int { return 36 }
fn KW_CONTINUE() -> int { return 37 }
fn KW_RETURN() -> int { return 38 }
fn KW_TRUE() -> int { return 39 }
fn KW_FALSE() -> int { return 40 }
fn KW_NONE() -> int { return 41 }      // has the number of a keyword as a name, but its token is a TK_NAME
fn KW_SELF() -> int { return 42 }
fn KW_SELFTYPE() -> int { return 43 }
fn KW_PUB() -> int { return 44 }
fn KW_AS() -> int { return 45 }
fn KW_IS() -> int { return 46 }
fn KW_LAST() -> int { return 46 }

// Punctuation
fn PU_LPAR() -> int { return 64 }
fn PU_RPAR() -> int { return 65 }
fn PU_LBRK() -> int { return 66 }
fn PU_RBRK() -> int { return 67 }
fn PU_LBRC() -> int { return 68 }
fn PU_RBRC() -> int { return 69 }
fn PU_COMMA() -> int { return 70 }
fn PU_SEMI() -> int { return 71 }
fn PU_COLON() -> int { return 72 }
fn PU_COLON2() -> int { return 73 }   // ::
fn PU_DOT() -> int { return 74 }
fn PU_DOT2() -> int { return 75 }
fn PU_DOT2EQ() -> int { return 76 }   // ..=
fn PU_DOT3() -> int { return 77 }
fn PU_ARROW() -> int { return 78 }    // ->
fn PU_FAT() -> int { return 79 }      // =>
fn PU_QUEST() -> int { return 80 }
fn PU_QUEST2() -> int { return 81 }   // ??
fn PU_AT() -> int { return 83 }
fn PU_HASH() -> int { return 84 }
fn PU_DOLLAR() -> int { return 85 }
fn PU_EQ() -> int { return 86 }
fn PU_EQ2() -> int { return 87 }
fn PU_EQ3() -> int { return 88 }
fn PU_NE() -> int { return 89 }
fn PU_NE3() -> int { return 90 }      // !==
fn PU_BANG() -> int { return 91 }
fn PU_LT() -> int { return 93 }
fn PU_LE() -> int { return 94 }
fn PU_GT() -> int { return 95 }
fn PU_GE() -> int { return 96 }
fn PU_SHL() -> int { return 97 }
fn PU_SHR() -> int { return 98 }
fn PU_LAND() -> int { return 99 }
fn PU_LOR() -> int { return 100 }
fn PU_AND() -> int { return 101 }
fn PU_OR() -> int { return 102 }
fn PU_PIPE() -> int { return 103 }    // |>
fn PU_XOR() -> int { return 104 }
fn PU_INV() -> int { return 105 }
fn PU_ADD() -> int { return 106 }
fn PU_WADD() -> int { return 107 }    // +%
fn PU_SADD() -> int { return 108 }    // +|
fn PU_INC() -> int { return 109 }     // ++
fn PU_SUB() -> int { return 110 }
fn PU_WSUB() -> int { return 111 }
fn PU_SSUB() -> int { return 112 }
fn PU_DEC() -> int { return 113 }     // --
fn PU_MUL() -> int { return 114 }
fn PU_WMUL() -> int { return 115 }
fn PU_SMUL() -> int { return 116 }
fn PU_POW() -> int { return 117 }     // **
fn PU_DIV() -> int { return 118 }
fn PU_REM() -> int { return 119 }
fn PU_ADDEQ() -> int { return 120 }
fn PU_SUBEQ() -> int { return 121 }
fn PU_MULEQ() -> int { return 122 }
fn PU_DIVEQ() -> int { return 123 }
fn PU_REMEQ() -> int { return 124 }
fn PU_ANDEQ() -> int { return 125 }
fn PU_OREQ() -> int { return 126 }
fn PU_XOREQ() -> int { return 127 }
fn PU_SHLEQ() -> int { return 128 }
fn PU_SHREQ() -> int { return 129 }
fn PU_WALRUS() -> int { return 130 }  // :=
fn PU_BSLASH() -> int { return 131 }
fn PU_WADDEQ() -> int { return 132 }  // +%=
fn PU_WSUBEQ() -> int { return 133 }
fn PU_WMULEQ() -> int { return 134 }
fn PU_SADDEQ() -> int { return 135 }  // +|=
fn PU_SSUBEQ() -> int { return 136 }
fn PU_SMULEQ() -> int { return 137 }
