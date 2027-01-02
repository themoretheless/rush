// A JSON array of strings is also a YAML sequence. Parse each input independently.
#include <stdio.h>
#include <yaml.h>

static int accepts(const yaml_node_t *node) {
    yaml_parser_t parser;
    if (!yaml_parser_initialize(&parser)) return -1;
    yaml_parser_set_input_string(&parser, node->data.scalar.value, node->data.scalar.length);
    int ok = 0;
    for (;;) {
        yaml_event_t event;
        if (!yaml_parser_parse(&parser, &event)) break;
        ok = event.type == YAML_STREAM_END_EVENT;
        yaml_event_delete(&event);
        if (ok) break;
    }
    yaml_parser_delete(&parser);
    return ok;
}

int main(void) {
    yaml_parser_t parser;
    yaml_document_t doc;
    if (!yaml_parser_initialize(&parser)) return 1;
    yaml_parser_set_input_file(&parser, stdin);
    if (!yaml_parser_load(&parser, &doc)) return 1;
    yaml_node_t *seq = yaml_document_get_root_node(&doc);
    if (!seq || seq->type != YAML_SEQUENCE_NODE) return 1;
    putchar('[');
    for (yaml_node_item_t *i = seq->data.sequence.items.start; i < seq->data.sequence.items.top; ++i) {
        yaml_node_t *node = yaml_document_get_node(&doc, *i);
        if (!node || node->type != YAML_SCALAR_NODE) return 1;
        int ok = accepts(node);
        if (ok < 0) return 1;
        if (i != seq->data.sequence.items.start) putchar(',');
        fputs(ok ? "\"ok\"" : "\"Err\"", stdout);
    }
    puts("]");
    yaml_document_delete(&doc);
    yaml_parser_delete(&parser);
    return 0;
}
