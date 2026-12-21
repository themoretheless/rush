// The tables are compiler scratch. Their backing is discarded with the
// token tape. No part of a runtime value points at a descriptor here.
#define RX_TRAITS 2097152
#define F_VIRTUAL 119
#define TR_NAME 0
#define TR_TYPE 8
#define TR_FIRST 12
#define TR_END 16
#define TR_ARITY 20
#define TR_PARAM 24
#define TR_ARG_LIMIT 4
#define TR_ASSOC 32
#define TR_SIZE 40
#define TR_LIMIT 32

#define TI_TRAIT 0
#define TI_SELF 8
#define TI_FIRST 12
#define TI_ARG 16
#define TI_ASSOC 20
#define TI_SIZE 24
#define TI_LIMIT 128

#define TB_PARAMS 0
#define TB_INDEX 8
#define TB_ARITY 12
#define TB_NAME 16
#define TB_ARGUMENT 24
#define TB_SIZE 32
#define TB_LIMIT 128

#define TR_ACTIVE ENUM_END
#define TI_ACTIVE (TR_ACTIVE+8)
#define TR_COUNT (TI_ACTIVE+8)
#define TI_COUNT (TR_COUNT+4)
#define TB_COUNT (TI_COUNT+4)
#define TR_TABLE (TB_COUNT+8)
#define TI_TABLE (TR_TABLE+TR_LIMIT*TR_SIZE)
#define TB_TABLE (TI_TABLE+TI_LIMIT*TI_SIZE)
#define TRAITS_END (TB_TABLE+TB_LIMIT*TB_SIZE)
