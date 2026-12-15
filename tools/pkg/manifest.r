// A deliberately small TOML subset. Reject unsupported syntax and repeat
// keys. Store byte ranges so edits preserve comments and unrelated lines.
struct Cursor {b:readonly Bytes,i:int,bad:int}
fn cursor(b:Bytes) -> Cursor {return Cursor{b:b,i:0,bad:b.bad}}
fn current(c:Cursor) -> int {
  if c.i>=c.b.n {return -1}
  return c.b.data[c.i]
}
fn space(mut c:Cursor) -> int {
  while current(c)==32 || current(c)==9 {c.i+=1}
  return c.i
}
fn take(mut c:Cursor,x:int) -> int {
  space(c)
  if current(c)!=x {return 0}
  c.i+=1
  return 1
}
fn finish(mut c:Cursor) -> int {
  space(c)
  if current(c)==35 {
    while c.i<c.b.n && current(c)!=10 {c.i+=1}
  }
  if current(c)==13 {c.i+=1}
  if current(c)==10 {c.i+=1;return 1}
  return c.i==c.b.n
}
fn word(mut c:Cursor) -> str {
  let start=space(c)
  while letter(current(c)) || digit(current(c)) {c.i+=1}
  return io_string(c.b.data,start,c.i-start)
}
fn quoted(mut c:Cursor) -> str {
  if !take(c,34) {c.bad=1;return ""}
  let first=c.i
  while current(c)!=34 {
    if current(c)<32 || current(c)==92 || current(c)==127 {c.bad=1;return ""}
    c.i+=1
  }
  c.i+=1
  return io_string(c.b.data,first,c.i-first-1)
}
fn quote(mut out:Bytes,s:str) -> int {
  byte(out,34)
  add(out,s)
  return byte(out,34)
}
fn entry(mut out:Bytes,key:str,value:str) -> int {
  add(out,key);add(out," = ");quote(out,value);return byte(out,10)
}
struct Dependency {name:str,req:str,range:Range,local:str,repo:Git,start:int,end:int}
fn dep(name:str,req:str,local:str) -> Dependency {
  return Dependency{name:name,req:req,range:requirement(req),local:local,repo:git("","",""),start:0,end:0}
}
struct Package {
  name:str,ver:str,rush:str,kind:str,dir:str,manifest:readonly Bytes,
  deps:Dependency[],n:int,insert:int,ver_start:int,ver_end:int,
  source:readonly Bytes,digest:str,registry:int,repo:Git,visit:int,problem:str
}
fn blank() -> Package {
  return Package{name:"",ver:"",rush:"",kind:"",dir:"",manifest:bytes(0),
    deps:array(0,dep("","","")),n:0,insert:-1,ver_start:0,ver_end:0,
    source:bytes(0),digest:"",registry:0,repo:git("","",""),visit:0,problem:""}
}
fn lookup(p:Package,name:str) -> int {
  for i in irange(0,p.n) {if same(p.deps[i].name,name) {return i}}
  return -1
}
fn problem(mut p:Package,msg:str) -> Package {
  p.problem=join(p.dir,"/Rush.toml: ",msg)
  return p
}
fn read_dep(mut c:Cursor,name:str) -> Dependency {
  if !take(c,123) {return dep(name,quoted(c),"")}
  mut local=""
  mut req=""
  mut s=git("","","")
  while !c.bad {
    let key=word(c)
    if !take(c,61) {c.bad=1;break}
    let val=quoted(c)
    if !len(val) {c.bad=1;break}
    if same(key,"version") && !len(req) {req=val}
    else if same(key,"path") && !len(local) {local=val}
    else if same(key,"git") && !len(s.url) {s.url=val}
    else if same(key,"branch") && !len(s.ref) {s.ref=cat("refs/heads/",val)}
    else if same(key,"tag") && !len(s.ref) {s.ref=cat("refs/tags/",val)}
    else if same(key,"rev") && !len(s.ref) && hex_id(val) {s.ref=val}
    else if same(key,"subdir") && !len(s.sub) {s.sub=val}
    else if same(key,"package") && !len(s.actual) && valid_name(val) {s.actual=val}
    else {c.bad=1}
    if !take(c,44) {break}
  }
  if !take(c,125) {c.bad=1}
  if !len(req) {req="*"}
  mut d=dep(name,req,local)
  if len(s.url) {
    if !len(s.ref) {s.ref="HEAD"}
    if len(local) || !valid_git(s) {c.bad=1}
    d.repo=s
  } else if !len(local) || len(s.ref) || len(s.sub) || len(s.actual) || data(local).data[0]==47 {c.bad=1}
  return d
}
fn package(dir:str,b:Bytes) -> Package {
  mut p=blank()
  p.dir=dir
  p.manifest=b
  if b.bad {return problem(p,"cannot read manifest")}
  if b.n>262144 {return problem(p,"manifest too large")}
  mut c=cursor(b)
  mut section=0
  while c.i<b.n {
    let first=c.i
    if finish(c) {
      // Skip comments and blank lines.
    } else if take(c,91) {
      let key=word(c)
      if !take(c,93) || !finish(c) {return problem(p,"invalid section")}
      if same(key,"package") && !section {section=1}
      else if same(key,"dependencies") && section==1 {section=2;p.insert=c.i}
      else {return problem(p,cat("unexpected section ",key))}
    } else {
      let name=word(c)
      if !len(name) || !take(c,61) {return problem(p,cat("expected assignment at byte ",number(first)))}
      let start=space(c)
      if section==1 {
        let value=quoted(c)
        let end=c.i
        if c.bad || !len(value) || !finish(c) {return problem(p,cat("invalid value for ",name))}
        if same(name,"name") && !len(p.name) {p.name=value}
        else if same(name,"version") && !len(p.ver) {p.ver=value;p.ver_start=start;p.ver_end=end}
        else if same(name,"kind") && !len(p.kind) {p.kind=value}
        else if same(name,"rush") && !len(p.rush) {p.rush=value}
        else {return problem(p,cat("unknown or repeated field ",name))}
      } else if section==2 {
        if !valid_name(name) || lookup(p,name)>=0 {return problem(p,cat("invalid or repeated dependency ",name))}
        mut d=read_dep(c,name)
        if c.bad || d.range.min<0 || !finish(c) {return problem(p,cat("invalid dependency ",name))}
        d.start=first;d.end=c.i
        if p.n>=128 {return problem(p,"too many dependencies")}
        if p.n==len(p.deps) {
          mut more=array(p.n*2+4,dep("","",""))
          if len(more)<=p.n {return problem(p,"dependency allocation failed")}
          for j in irange(0,p.n) {more[j]=p.deps[j]}
          p.deps=more
        }
        p.deps[p.n]=d
        p.n+=1
        p.insert=c.i
      } else {return problem(p,"expected [package]")}
    }
  }
  if !valid_name(p.name) {return problem(p,"invalid or missing package name")}
  if version(p.ver)<0 {return problem(p,cat("invalid package version ",p.ver))}
  if !same(p.kind,"bin") && !same(p.kind,"lib") {return problem(p,"kind must be bin or lib")}
  if !compatible(p.rush) {return problem(p,join("requires Rush ",p.rush,cat(", installed ",rush_version())))}
  return p
}
fn manifest(dir:str) -> Package {
  return package(dir,read_file(path(dir,"Rush.toml")))
}
fn new_manifest(name:str,kind:str) -> Bytes {
  mut b=bytes(128)
  add(b,"[package]");byte(b,10)
  entry(b,"name",name)
  entry(b,"version","0.1.0")
  entry(b,"rush",cat("^",rush_version()))
  entry(b,"kind",kind)
  byte(b,10);add(b,"[dependencies]");byte(b,10)
  return b
}
fn edit(p:Package,start:int,end:int,content:Bytes) -> Package {
  mut out=bytes(p.manifest.n+content.n)
  span(out,p.manifest,0,start)
  span(out,content,0,content.n)
  span(out,p.manifest,end,p.manifest.n)
  return package(p.dir,out)
}
fn set_version(mut p:Package,op:str) -> Package {
  let next=bump(p.ver,op)
  if !len(next) {return problem(p,"expected patch, minor, major or higher stable version")}
  mut b=bytes(24);quote(b,next)
  return edit(p,p.ver_start,p.ver_end,b)
}
fn set_dep(mut p:Package,d:Dependency,remove:int) -> Package {
  let i=lookup(p,d.name)
  if remove {
    if i<0 {return problem(p,cat("no dependency named ",d.name))}
    return edit(p,p.deps[i].start,p.deps[i].end,bytes(0))
  }
  mut b=bytes(128)
  mut start=p.insert
  mut end=p.insert
  if i>=0 {start=p.deps[i].start;end=p.deps[i].end}
  else {
    if start<0 {start=p.manifest.n;end=start}
    if start && p.manifest.data[start-1]!=10 {byte(b,10)}
    if p.insert<0 {add(b,"[dependencies]");byte(b,10)}
  }
  add(b,d.name);add(b," = ")
  if len(d.repo.url) {
    let s=d.repo
    add(b,"{ git = ");quote(b,s.url)
    if begins(s.ref,"refs/heads/") {add(b,", branch = ");quote(b,drop(s.ref,11))}
    else if begins(s.ref,"refs/tags/") {add(b,", tag = ");quote(b,drop(s.ref,10))}
    else if !same(s.ref,"HEAD") {add(b,", rev = ");quote(b,s.ref)}
    if len(s.sub) {add(b,", subdir = ");quote(b,s.sub)}
    if len(s.actual) {add(b,", package = ");quote(b,s.actual)}
    if !same(d.req,"*") {add(b,", version = ");quote(b,d.req)}
    add(b," }")
  } else if len(d.local) {
    add(b,"{ path = ");quote(b,d.local);add(b,", version = ");quote(b,d.req);add(b," }")
  } else {quote(b,d.req)}
  byte(b,10)
  return edit(p,start,end,b)
}
