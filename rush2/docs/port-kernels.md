# Реестр точек входа src/kernels

Реестр содержит 83 объявления Rush 1 до раскрытия макросов. Для 25 исходных переносов см. [парную проверку](packed-parity.md) и [проверку по платформам](packed-cross.md). Из следующих 58 объявлений 37 реализованы на ARM64, включая макрос 26 математических функций. Ещё 21 точка доступна на macOS ARM64 через отдельный ABI для Metal и ONNX. [Проверки и ограничения](parity58.md).

| Rush 1 | Объявление | Rush 2 |
|---|---|---|
| [bitmaps.S#18](../../src/kernels/bitmaps.S#L18) | `rush_io_mask64` | [`rk_io_mask64`](../runtime/arm64/packed_selection.S) |
| [bitmaps.S#178](../../src/kernels/bitmaps.S#L178) | `rush_io_compact64` | [`rk_io_compact64`](../runtime/arm64/packed_selection.S) |
| [gather.S#46](../../src/kernels/gather.S#L46) | `rush_io_gather8` | [`rk_io_gather8`](../runtime/arm64/packed_spans.S#L43), `packed.gather8` |
| [gather.S#213](../../src/kernels/gather.S#L213) | `rush_io_ramp64` | [`rk_io_ramp64`](../runtime/arm64/packed_spans.S#L244), `packed.ramp64` |
| [gather.S#280](../../src/kernels/gather.S#L280) | `rush_io_concat8` | [`rk_io_concat8`](../runtime/arm64/packed_spans.S#L311), `packed.concat8` |
| [gather.S#361](../../src/kernels/gather.S#L361) | `rush_io_token8` | [`rk_io_token8`](../runtime/arm64/packed_spans.S#L401), `packed.token8` |
| [gather.S#453](../../src/kernels/gather.S#L453) | `rush_io_words8` | [`rk_io_words8`](../runtime/arm64/packed_spans.S#L493), `packed.words8` |
| [grams.inc#13](../../src/kernels/grams.inc#L13) | `rush_asm_u8_gram_add` | [`rk_asm_u8_gram_add`](../runtime/arm64/packed_spans.S#L1068), `packed.u8_gram_add` |
| [math.S#6](../../src/kernels/math.S#L6) | `rush_math_$0` | [`rk_math_$0`](../runtime/arm64/packed_math.S) |
| [matvec.S#9](../../src/kernels/matvec.S#L9) | `rush_io_tile8` | [`rk_io_tile8`](../runtime/arm64/packed_tiles.S#L228), `packed.tile8` |
| [matvec.S#51](../../src/kernels/matvec.S#L51) | `rush_io_tile8x4` | [`rk_io_tile8x4`](../runtime/arm64/packed_tiles.S#L269), `packed.tile8x4` |
| [matvec.S#126](../../src/kernels/matvec.S#L126) | `rush_io_matvec8` | [`rk_io_matvec8`](../runtime/arm64/packed_tiles.S#L343), `packed.matvec8` |
| [matvec.S#311](../../src/kernels/matvec.S#L311) | `rush_asm_f64_matmul` | [`rk_asm_f64_matmul`](../runtime/arm64/packed_matrix.S) |
| [matvec.S#724](../../src/kernels/matvec.S#L724) | `rush_asm_f32_dot` | [`rk_asm_f32_dot`](../runtime/arm64/packed_matrix.S) |
| [matvec.S#784](../../src/kernels/matvec.S#L784) | `rush_asm_f32_matmul` | [`rk_asm_f32_matmul`](../runtime/arm64/packed_matrix.S) |
| [matvec.S#904](../../src/kernels/matvec.S#L904) | `rush_asm_f32_matvec` | [`rk_asm_f32_matvec`](../runtime/arm64/packed_matrix.S) |
| [matvec.S#1105](../../src/kernels/matvec.S#L1105) | `rush_asm_q8_0_matvec` | [`rk_asm_q8_0_matvec`](../runtime/arm64/packed_matrix.S) |
| [matvec.S#1113](../../src/kernels/matvec.S#L1113) | `rush_asm_q4_0_matvec` | [`rk_asm_q4_0_matvec`](../runtime/arm64/packed_matrix.S) |
| [matvec.S#1553](../../src/kernels/matvec.S#L1553) | `rush_asm_f32_rms_norm` | [`rk_asm_f32_rms_norm`](../runtime/arm64/packed_matrix.S) |
| [matvec.S#1740](../../src/kernels/matvec.S#L1740) | `rush_asm_f32_softmax` | [`rk_asm_f32_softmax`](../runtime/arm64/packed_matrix.S) |
| [matvec.S#1873](../../src/kernels/matvec.S#L1873) | `rush_asm_f32_swiglu` | [`rk_asm_f32_swiglu`](../runtime/arm64/packed_activation.S#L77), `packed.f32_swiglu` |
| [matvec.S#1954](../../src/kernels/matvec.S#L1954) | `rush_asm_f32_axpy` | [`rk_asm_f32_axpy`](../runtime/arm64/packed_matrix.S) |
| [matvec.S#2012](../../src/kernels/matvec.S#L2012) | `rush_asm_f32_rope` | [`rk_asm_f32_rope`](../runtime/arm64/packed_matrix.S) |
| [metal.S#327](../../src/kernels/metal.S#L327) | `rush_mtl_destroy` | [`rk_mtl_destroy`](../runtime/arm64/packed_metal.S), macOS |
| [metal.S#365](../../src/kernels/metal.S#L365) | `rush_io_mtl_open` | [`rk_io_mtl_open`](../runtime/arm64/packed_metal.S), macOS |
| [metal.S#412](../../src/kernels/metal.S#L412) | `rush_io_mtl_close` | [`rk_io_mtl_close`](../runtime/arm64/packed_metal.S), macOS |
| [metal.S#440](../../src/kernels/metal.S#L440) | `rush_io_mtl_name` | [`rk_io_mtl_name`](../runtime/arm64/packed_metal.S), macOS |
| [metal.S#460](../../src/kernels/metal.S#L460) | `rush_io_mtl_error` | [`rk_io_mtl_error`](../runtime/arm64/packed_metal.S), macOS |
| [metal.S#481](../../src/kernels/metal.S#L481) | `rush_io_mtl_info` | [`rk_io_mtl_info`](../runtime/arm64/packed_metal.S), macOS |
| [metal_commands.inc#3](../../src/kernels/metal_commands.inc#L3) | `rush_io_mtl_buffer` | [`rk_io_mtl_buffer`](../runtime/arm64/packed_metal.S), macOS |
| [metal_commands.inc#50](../../src/kernels/metal_commands.inc#L50) | `rush_io_mtl_upload` | [`rk_io_mtl_upload`](../runtime/arm64/packed_metal.S), macOS |
| [metal_commands.inc#54](../../src/kernels/metal_commands.inc#L54) | `rush_io_mtl_read` | [`rk_io_mtl_read`](../runtime/arm64/packed_metal.S), macOS |
| [metal_commands.inc#166](../../src/kernels/metal_commands.inc#L166) | `rush_io_mtl_compile` | [`rk_io_mtl_compile`](../runtime/arm64/packed_metal.S), macOS |
| [metal_commands.inc#259](../../src/kernels/metal_commands.inc#L259) | `rush_io_mtl_dispatch_async` | [`rk_io_mtl_dispatch_async`](../runtime/arm64/packed_metal.S), macOS |
| [metal_commands.inc#264](../../src/kernels/metal_commands.inc#L264) | `rush_io_mtl_run` | [`rk_io_mtl_run`](../runtime/arm64/packed_metal.S), macOS |
| [metal_commands.inc#469](../../src/kernels/metal_commands.inc#L469) | `rush_io_mtl_wait` | [`rk_io_mtl_wait`](../runtime/arm64/packed_metal.S), macOS |
| [metal_commands.inc#489](../../src/kernels/metal_commands.inc#L489) | `rush_io_mtl_view_i64` | [`rk_io_mtl_view_i64`](../runtime/arm64/packed_metal.S), macOS |
| [metal_commands.inc#490](../../src/kernels/metal_commands.inc#L490) | `rush_io_mtl_view_f64` | [`rk_io_mtl_view_f64`](../runtime/arm64/packed_metal.S), macOS |
| [metal_commands.inc#496](../../src/kernels/metal_commands.inc#L496) | `rush_io_mtl_view_u8` | [`rk_io_mtl_view_u8`](../runtime/arm64/packed_metal.S), macOS |
| [ort.S#124](../../src/kernels/ort.S#L124) | `rush_ort_destroy` | [`rk_ort_destroy`](../runtime/arm64/packed_ort.S), macOS |
| [ort.S#149](../../src/kernels/ort.S#L149) | `rush_io_ort_close` | [`rk_io_ort_close`](../runtime/arm64/packed_ort.S), macOS |
| [ort.S#160](../../src/kernels/ort.S#L160) | `rush_io_ort_name` | [`rk_io_ort_name`](../runtime/arm64/packed_ort.S), macOS |
| [ort.S#179](../../src/kernels/ort.S#L179) | `rush_io_ort_open` | [`rk_io_ort_open`](../runtime/arm64/packed_ort.S), macOS |
| [ort.S#301](../../src/kernels/ort.S#L301) | `rush_io_ort_run` | [`rk_io_ort_run`](../runtime/arm64/packed_ort.S), macOS |
| [records.inc#9](../../src/kernels/records.inc#L9) | `rush_asm_u8_count_records` | [`rk_asm_u8_count_records`](../runtime/arm64/packed_spans.S#L624), `packed.u8_count_records` |
| [scatter.S#9](../../src/kernels/scatter.S#L9) | `rush_io_scatter32` | [`rk_io_scatter32`](../runtime/arm64/packed_tiles.S#L9), `packed.scatter32` |
| [scatter.S#87](../../src/kernels/scatter.S#L87) | `rush_io_sparse_tile8` | [`rk_io_sparse_tile8`](../runtime/arm64/packed_tiles.S#L117), `packed.sparse_tile8` |
| [simd.S#9](../../src/kernels/simd.S#L9) | `rush_crc32_hash` | [`rk_crc32_hash`](../runtime/arm64/packed_index.S#L8), `packed.crc32_hash` |
| [simd.S#44](../../src/kernels/simd.S#L44) | `rush_simd_skip_ws` | [`rk_simd_skip_ws`](../runtime/arm64/packed_index.S#L42), `packed.skip_ws` |
| [simd.S#96](../../src/kernels/simd.S#L96) | `rush_simd_scan_ident` | [`rk_simd_scan_ident`](../runtime/arm64/packed_index.S#L93), `packed.scan_ident` |
| [simd.S#155](../../src/kernels/simd.S#L155) | `rush_abi_version` | [`rk_abi_version`](../runtime/arm64/packed_views.S) |
| [simd.S#162](../../src/kernels/simd.S#L162) | `rush_simd_vec4_dot` | [`rk_simd_vec4_dot`](../runtime/arm64/packed_views.S) |
| [simd.S#170](../../src/kernels/simd.S#L170) | `rush_simd_vec4_dot4` | [`rk_simd_vec4_dot4`](../runtime/arm64/packed_views.S) |
| [simd.S#196](../../src/kernels/simd.S#L196) | `rush_simd_vec4_dot_many` | [`rk_simd_vec4_dot_many`](../runtime/arm64/packed_views.S) |
| [simd.S#227](../../src/kernels/simd.S#L227) | `rush_asm_vec4_dot_many` | [`rk_asm_vec4_dot_many`](../runtime/arm64/packed_views.S) |
| [simd.S#284](../../src/kernels/simd.S#L284) | `rush_asm_vec4_dot4` | [`rk_asm_vec4_dot4`](../runtime/arm64/packed_views.S) |
| [simd.S#334](../../src/kernels/simd.S#L334) | `rush_simd_vec4_add` | [`rk_simd_vec4_add`](../runtime/arm64/packed_views.S) |
| [simd.S#345](../../src/kernels/simd.S#L345) | `rush_simd_vec4_fma` | [`rk_simd_vec4_fma`](../runtime/arm64/packed_views.S) |
| [simd.S#356](../../src/kernels/simd.S#L356) | `rush_simd_f64_sum` | [`rk_simd_f64_sum`](../runtime/arm64/packed_views.S) |
| [simd.S#389](../../src/kernels/simd.S#L389) | `rush_asm_str_hash` | [`rk_asm_str_hash`](../runtime/arm64/packed_views.S) |
| [simd.S#400](../../src/kernels/simd.S#L400) | `rush_asm_u8_hash` | [`rk_asm_u8_hash`](../runtime/arm64/packed_views.S) |
| [simd.S#420](../../src/kernels/simd.S#L420) | `rush_asm_str_eq` | [`rk_asm_str_eq`](../runtime/arm64/packed_views.S) |
| [simd.S#436](../../src/kernels/simd.S#L436) | `rush_asm_u8_eq` | [`rk_asm_u8_eq`](../runtime/arm64/packed_views.S) |
| [simd.S#504](../../src/kernels/simd.S#L504) | `rush_asm_u8_find` | [`rk_asm_u8_find`](../runtime/arm64/packed_views.S) |
| [simd.S#650](../../src/kernels/simd.S#L650) | `rush_asm_u8_find_byte` | [`rk_asm_u8_find_byte`](../runtime/arm64/packed_views.S) |
| [simd.S#704](../../src/kernels/simd.S#L704) | `rush_asm_u8_crc32c` | [`rk_asm_u8_crc32c`](../runtime/arm64/packed_views.S) |
| [simd.S#708](../../src/kernels/simd.S#L708) | `rush_asm_u8_crc32` | [`rk_asm_u8_crc32`](../runtime/arm64/packed_views.S) |
| [simd.S#764](../../src/kernels/simd.S#L764) | `rush_asm_u8_le` | [`rk_asm_u8_le`](../runtime/arm64/packed_views.S) |
| [simd.S#768](../../src/kernels/simd.S#L768) | `rush_asm_u8_put_le` | [`rk_asm_u8_put_le`](../runtime/arm64/packed_views.S) |
| [simd.S#817](../../src/kernels/simd.S#L817) | `rush_asm_f64_filter_gt` | [`rk_asm_f64_filter_gt`](../runtime/arm64/packed_index.S#L154), `packed.f64_filter_gt` |
| [simd.S#905](../../src/kernels/simd.S#L905) | `rush_asm_buf_gather` | [`rk_asm_buf_gather`](../runtime/arm64/packed_index.S#L241), `packed.buf_gather` |
| [simd.S#979](../../src/kernels/simd.S#L979) | `rush_asm_f64_scatter_add` | [`rk_asm_f64_scatter_add`](../runtime/arm64/packed_index.S#L314), `packed.f64_scatter_add` |
| [simd.S#1055](../../src/kernels/simd.S#L1055) | `rush_asm_buf_gather2` | [`rk_asm_buf_gather2`](../runtime/arm64/packed_index.S#L389), `packed.buf_gather2` |
| [simd.S#1145](../../src/kernels/simd.S#L1145) | `rush_asm_buf_gather_join3` | [`rk_asm_buf_gather_join3`](../runtime/arm64/packed_index.S#L478), `packed.buf_gather_join3` |
| [simd.S#1306](../../src/kernels/simd.S#L1306) | `rush_asm_u8_ht_lookup` | [`rk_asm_u8_ht_lookup`](../runtime/arm64/packed_views.S) |
| [topk.S#8](../../src/kernels/topk.S#L8) | `rush_io_top64` | [`rk_io_top64`](../runtime/arm64/packed_selection.S) |
| [vectors.S#40](../../src/kernels/vectors.S#L40) | `rush_io_dot32` | [`rk_io_dot32`](../runtime/arm64/packed_quantize.S) |
| [vectors.S#45](../../src/kernels/vectors.S#L45) | `rush_io_dot32x` | [`rk_io_dot32x`](../runtime/arm64/packed_quantize.S) |
| [vectors.S#92](../../src/kernels/vectors.S#L92) | `rush_io_doti8` | [`rk_io_doti8`](../runtime/arm64/packed_quantize.S#L41), `packed.doti8` |
| [vectors.S#139](../../src/kernels/vectors.S#L139) | `rush_io_pack_i8` | [`rk_io_pack_i8`](../runtime/arm64/packed_quantize.S#L87), `packed.pack_i8` |
| [vectors.S#195](../../src/kernels/vectors.S#L195) | `rush_io_unit8` | [`rk_io_unit8`](../runtime/arm64/packed_quantize.S#L142), `packed.unit8` |
| [vectors.S#283](../../src/kernels/vectors.S#L283) | `rush_io_normalize32` | [`rk_io_normalize32`](../runtime/arm64/packed_quantize.S#L229), `packed.normalize32` |
| [vectors.S#355](../../src/kernels/vectors.S#L355) | `rush_io_neumaier` | [`rk_io_neumaier`](../runtime/arm64/packed_quantize.S) |
