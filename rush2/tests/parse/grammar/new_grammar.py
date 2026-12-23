"""The corrected grammar. The text between the quotes is what the report proposes for 01-syntax.md 1.2."""

NEW = r"""
file      = ( rights END )? ( item | stmt END )*
rights    = 'uses' ~effect,+
effect    = path ( ^'(' free( expr,* ) ')' )?
item      = attr* 'pub'? ( ( use | alias | const | static | newtype | extern ) END | ( fn | struct | enum | trait | impl | test | bench ) END? )
attr      = '@' NAME ( ^'(' arg,* ')' )?
use       = 'use' ~path ( ~'as' NAME | '.' '{' NAME,* '}' )?
alias     = 'type' ~NAME generics? '=' type
const     = 'const' NAME ( ':' type )? '=' expr
static    = 'static' NAME ( ':' type )? '=' expr
test      = 'test' ~STRING ( 'for' param,+ )? clause* block
bench     = 'bench' ~STRING block

extern    = 'extern' ~fnhead !clauseword
fn        = fnhead block | ( 'prove' | 'lemma' ) ~fnhead block
fnhead    = 'fn' WORD generics? ^'(' param,* ')' ( '->' type | ~'!' ~error? )? clause*
param     = attr* 'mut'? NAME ':' type ( '=' expr )? | 'mut'? 'self'
generics  = ^'<' ( NAME ( ':' bounds )? ( '=' type )? ),* '>'
bounds    = bound ( '+' bound )*
bound     = path targs?
clause    = where | 'uses' effect,+ | 'noalloc' | 'notrap' | 'total' | 'decreases' h( or ),+
          | ( 'requires' | 'ensures' ) ( NAME ':' )? h( fact )
where     = 'where' ( type ':' bounds ),+
clauseword = 'where' | 'uses' | 'noalloc' | 'notrap' | 'total' | 'decreases' | 'requires' | 'ensures' | 'invariant'

struct    = 'struct' NAME generics? '{' ( ( field | rule ) sep | fn sep? )* '}'
newtype   = 'struct' NAME generics? ^'(' ( 'pub'? type ),* ')'
field     = attr* 'pub'? WORD ':' type ( '=' expr )?
rule      = 'invariant' ( NAME ':' )? fact
enum      = 'enum' NAME generics? ( ':' type )? '{' ( attr* variant sep )* '}'
variant   = NAME ( ^'(' ( ( WORD ':' )? type ),* ')' )? ( '=' expr )?
trait     = 'trait' NAME generics? ( ':' bounds )? '{' ( attr* ( fnhead ( block END? | !clauseword END ) | 'const' NAME ':' type END | 'type' NAME ( ':' bounds )? END ) )* '}'
impl      = 'impl' generics? ( bound 'for' )? type where? '{' ( attr* 'pub'? ( fn END? | const END | 'type' NAME '=' type END ) )* '}'
sep       = ',' | END

type      = 'dyn'? fntype | base ( ^'?' | ^'??' )* ( ~'!' ~error? )?
error     = !clauseword base
base      = path targs? | 'Self' ( '.' NAME )? | '[' type ( ';' expr )? ']' | '(' type,* ')' | 'dyn' ~path targs? | 'mut' base
fntype    = 'fn' '(' type,* ')' ( '->' type | ~'!' ~error? )?
targs     = ^'<' targ,* '>'
targ      = type !( '+' | '-' | '*' | '/' ) | !( type ( ',' | '>' ) | '[' ) add | !( '[' type ']' ) '[' ( '_' | add ),* ']'
path      = NAME ( '.' NAME )*

block     = '{' free( ( stmt END )* ) '}'
stmt      = let | lettensor | par | loops | NAME ':' loops | NAME ':' loop | assert | simple
let       = ( 'let' | 'mut' ) ( pat ( ':' type )? '=' expr ( 'else' block )? | NAME ( ':' type )? )
lettensor = 'let' NAME ~'[' ( NAME ( 'in' expr )? ),+ ']' '=' expr
par       = 'par' ( ^'(' arg,* ')' )? ~( for | lettensor )
loops     = for | while
for       = ( 'strict' ~'for' | 'for' ) pat 'in' ( h( expr ) | h( els ) '..' ) loopclause* block
while     = 'while' cond loopclause* block
loopclause = 'invariant' ( NAME ':' )? h( fact ) | 'decreases' h( or ),+
assert    = 'assert' fact ( 'by' 'exhaust' )? ( ',' expr )?
simple    = !( 'mut' | '||' | '.' ) action
action    = or ( ( '=' | opassign ) expr )? | jump | quant | closure
opassign  = '+=' | '-=' | '*=' | '/=' | '%=' | '&=' | '|=' | '^=' | '<<=' | '>' ^'>' ^'=' | ( '+%' | '-%' | '*%' | '+|' | '-|' | '*|' ) ^'='

cond      = h( condand ( '||' and )* )
condand   = condpart ( '&&' condpart )*
condpart  = 'let' pattern '=' cmp | cmp

fact      = quant | or
expr      = jump | quant | closure | or
jump      = 'return' ~expr? | 'break' ( ~LABEL | !LABEL ~expr )? | 'continue' ~LABEL?
quant     = ( 'forall' | 'exists' ) ( NAME 'in' rng | NAME ':' type ),+ ':' expr
closure   = ( '|' ( pat ( ':' type )? ),* '|' | '||' ) ( '->' type block | action )
or        = and ( '||' and )*
and       = cmp ( '&&' cmp )*
cmp       = rng ( ( cmpop rng )+ | 'is' pat )?
cmpop     = '==' | '!=' | !( targs ( '(' | '.' ) ) '<' | '<=' | '>' !( ^'>' | ^'=' ) | '>' ^'='
rng       = els ( ( '..' | '..=' ) els | '..' &( ')' | ']' | ',' ) )?
els       = bor ( '??' bor )* ( '??' jump )?
bor       = bxor ( BAR bxor )*
bxor      = band ( '^' band )*
band      = shift ( ~'&' shift )*
shift     = add ( ( '<<' | '>' ^'>' !( ^'=' ) ) add )*
add       = mul ( ( '+' | ~'-' | '+%' !( ^'=' ) | '-%' !( ^'=' ) | '+|' !( ^'=' ) | '-|' !( ^'=' ) ) mul )*
mul       = cast ( ( ~'*' | '/' | '%' | '*%' !( ^'=' ) | '*|' !( ^'=' ) ) cast )*
cast      = prefix ( 'as' base )*
prefix    = ( '-' | '!' | '~' | 'mut' ) prefix | 'spawn' post | post
post      = primary postfix*
postfix   = '.' WORD | '.' INT | ~'(' free( arg,* ) ')' | ~'[' free( index,* ) ']' | ^'?' | targs &( '(' | '.' )
primary   = INT | FLOAT | CHAR | STRING | FSTRING | BYTES | 'true' | 'false' | NAME | 'self' | 'Self' | '.' ^NAME | hole
          | '(' free( expr,* ) ')' | '[' free( expr,* ) ']' | '[' free( expr ';' expr ) ']'
          | if | match | loop | braces
braces [no h] = block | map | ( 'attempt' | 'region' ) ~block | 'scope' ( ^'(' free( arg,* ) ')' )? ~block
map       = '{' free( key ':' expr ( sep or ':' expr )* sep ) '}'
key       = STRING | FSTRING | num | 'true' | 'false'
hole      = '?' ^NAME | '?' !( ^NAME )
index     = expr | NAME 'in' expr | els ( '..' | '..=' ) '^' els
          | '^' els ( '..' &( ',' | ']' ) | ( '..' | '..=' ) '^'? els )? | ( '..' | '..=' ) '^'? els | '..' &( ',' | ']' )
arg       = ( WORD ':' )? expr | '..' expr
if        = 'if' 'const'? cond block ( 'else' ( if | block ) | !'else' )
loop      = 'loop' loopclause* block
match     = 'match' h( expr ) '{' free( arm* ) '}'
arm       = pattern ( 'if' or )? '=>' ( block ','? | !block simple sep )

pattern   = pat ( '|' pat )*
pat       = '_' | lit | num ( '..' | '..=' ) num | num '..' !num | ( '..' | '..=' ) num | path ( ^'(' ( ( WORD ':' )? pattern | '..' ),* ')' )?
          | NAME '@' pat | 'mut' NAME | '(' pattern,* ')' | '[' ( pattern | '..' NAME? ),* ']'
num       = '-'? ( INT | FLOAT ) | CHAR
lit       = num !( '..' | '..=' ) | STRING | 'true' | 'false'
"""
