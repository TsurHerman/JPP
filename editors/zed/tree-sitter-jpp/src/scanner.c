#include "tree_sitter/parser.h"

enum TokenType {
  GROUND_KEYWORD,
  GROUND_BODY,
  FIELD_INDEX,
  STRING_CONTENT,
};

void *tree_sitter_jpp_external_scanner_create(void) {
  return NULL;
}

void tree_sitter_jpp_external_scanner_destroy(void *payload) {
  (void)payload;
}

unsigned tree_sitter_jpp_external_scanner_serialize(void *payload, char *buffer) {
  (void)payload;
  (void)buffer;
  return 0;
}

void tree_sitter_jpp_external_scanner_deserialize(
  void *payload,
  const char *buffer,
  unsigned length
) {
  (void)payload;
  (void)buffer;
  (void)length;
}

bool tree_sitter_jpp_external_scanner_scan(
  void *payload,
  TSLexer *lexer,
  const bool *valid_symbols
) {
  (void)payload;

  // Error recovery enables every external symbol simultaneously.
  if (valid_symbols[GROUND_KEYWORD] &&
      valid_symbols[GROUND_BODY] &&
      valid_symbols[FIELD_INDEX] &&
      valid_symbols[STRING_CONTENT]) {
    return false;
  }

  if (valid_symbols[STRING_CONTENT] && !valid_symbols[GROUND_KEYWORD]) {
    bool has_content = false;
    while (!lexer->eof(lexer) &&
           lexer->lookahead != '"' &&
           lexer->lookahead != '\\' &&
           lexer->lookahead != '\n') {
      lexer->advance(lexer, false);
      has_content = true;
    }
    if (has_content) {
      lexer->mark_end(lexer);
      lexer->result_symbol = STRING_CONTENT;
      return true;
    }
    return false;
  }

  if (valid_symbols[GROUND_BODY] && !valid_symbols[GROUND_KEYWORD]) {
    unsigned depth = 1;
    bool has_content = false;

    while (!lexer->eof(lexer)) {
      int32_t c = lexer->lookahead;
      if (c == '{') {
        depth++;
        lexer->advance(lexer, false);
        has_content = true;
      } else if (c == '}') {
        depth--;
        if (depth == 0) {
          break;
        }
        lexer->advance(lexer, false);
        has_content = true;
      } else if (c == '"' || c == '\'') {
        int32_t quote = c;
        lexer->advance(lexer, false);
        has_content = true;
        while (!lexer->eof(lexer) && lexer->lookahead != quote && lexer->lookahead != '\n') {
          if (lexer->lookahead == '\\') {
            lexer->advance(lexer, false);
            if (!lexer->eof(lexer) && lexer->lookahead != '\n') {
              lexer->advance(lexer, false);
            }
          } else {
            lexer->advance(lexer, false);
          }
        }
        if (!lexer->eof(lexer) && lexer->lookahead == quote) {
          lexer->advance(lexer, false);
        }
      } else if (c == '/') {
        lexer->advance(lexer, false);
        has_content = true;
        if (lexer->lookahead == '/') {
          while (!lexer->eof(lexer) && lexer->lookahead != '\n') {
            lexer->advance(lexer, false);
          }
        }
      } else if (c == '\\') {
        lexer->advance(lexer, false);
        has_content = true;
        if (lexer->lookahead == '\\') {
          while (!lexer->eof(lexer) && lexer->lookahead != '\n') {
            lexer->advance(lexer, false);
          }
        }
      } else {
        lexer->advance(lexer, false);
        has_content = true;
      }
    }

    if (has_content) {
      lexer->mark_end(lexer);
      lexer->result_symbol = GROUND_BODY;
      return true;
    }
    return false;
  }

  while (lexer->lookahead == ' ' || lexer->lookahead == '\t' || lexer->lookahead == '\r') {
    lexer->advance(lexer, true);
  }

  if (valid_symbols[FIELD_INDEX] && lexer->lookahead >= '0' && lexer->lookahead <= '9') {
    while (lexer->lookahead >= '0' && lexer->lookahead <= '9') {
      lexer->advance(lexer, false);
    }
    lexer->mark_end(lexer);
    lexer->result_symbol = FIELD_INDEX;
    return true;
  }

  if (valid_symbols[GROUND_KEYWORD] && lexer->lookahead == 'z') {
    lexer->advance(lexer, false);
    if (lexer->lookahead == 'i') {
      lexer->advance(lexer, false);
      if (lexer->lookahead == 'g') {
        lexer->advance(lexer, false);
        if (lexer->lookahead == '{') {
          lexer->mark_end(lexer);
          lexer->result_symbol = GROUND_KEYWORD;
          return true;
        }
      }
    }
  }

  return false;
}
