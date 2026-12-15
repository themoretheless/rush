// Stable versions only. Three base-10^6 digits fit in a signed 64-bit int.
// Version 0.0.0 is valid. Negative values always indicate invalid input.
fn version_at(b:Bytes,start:int) -> int {
  mut pos=start
  mut result=0
  for k in irange(0,3) {
    if k>0 {
      if pos>=b.n || b.data[pos]!=46 {return -1}
      pos+=1
    }
    let first=pos
    mut v=0
    while pos<b.n && digit(b.data[pos]) {
      v=v*10+b.data[pos]-48
      if v>=1000000 {return -1}
      pos+=1
    }
    if first==pos || (pos-first>1 && b.data[first]==48) {return -1}
    result=result*1000000+v
  }
  if pos!=b.n {return -1}
  return result
}
fn version(s:str) -> int {return version_at(data(s),0)}
fn display(v:int) -> str {
  return join(number(v/1000000000000),".",join(number(v/1000000%1000000),".",number(v%1000000)))
}
fn bump(old:str,op:str) -> str {
  let v=version(old)
  mut step=0
  if same(op,"major") {step=1000000000000}
  if same(op,"minor") {step=1000000}
  if same(op,"patch") {step=1}
  if !step {
    if version(op)>v {return op}
    return ""
  }
  if v/step%1000000==999999 {return ""}
  return display((v/step+1)*step)
}
struct Range {min:int,max:int}
fn requirement(s:str) -> Range {
  let b=data(s)
  if same(s,"*") {return Range{min:0,max:1000000000000000000}}
  mut r=Range{min:-1,max:-1}
  if !b.n {return r}
  let c=b.data[0]
  let lo=version_at(b,c==94 || c==126 || c==61)
  if lo<0 {return r}
  r.min=lo
  mut unit=1
  if c==126 || (c==94 && lo>=1000000) {unit=1000000}
  if c==94 && lo>=1000000000000 {unit=1000000000000}
  r.max=(lo/unit+1)*unit
  return r
}
fn allows(r:Range,v:int) -> int {return r.min>=0 && r.min<=v && v<r.max}
fn compatible(s:str) -> int {return allows(requirement(s),version(rush_version()))}
