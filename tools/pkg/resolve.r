// The graph has one version per name. Keep locked registry versions until
// update. Try lower compatible releases when a transitive constraint fails.
readonly struct Pin {name:str,ver:str,source:str,digest:str,rev:str}
struct Graph {
  registry:str,items:Package[],n:int,pins:Pin[],np:int,update:int,target:str,offline:int,
  order:Package[],count:int,steps:int,problem:str,fatal:int
}
fn graph(mut root:Package,registry:str,update:int) -> Graph {
  let empty=Pin{name:"",ver:"",source:"",digest:"",rev:""}
  mut g=Graph{registry:registry,items:array(256,root),n:1,pins:array(256,empty),np:0,
    update:update,target:"",offline:0,order:array(256,blank()),count:0,steps:0,problem:"",fatal:0}
  return g
}
fn reject(mut g:Graph,msg:str) -> int {g.problem=msg;return 0}
fn node(g:Graph,name:str) -> int {
  for i in irange(0,g.n) {if same(g.items[i].name,name) {return i}}
  return -1
}
fn pin(g:Graph,name:str) -> int {
  for i in irange(0,g.np) {if same(g.pins[i].name,name) {return i}}
  return -1
}
fn origin(p:Package) -> str {
  if len(p.repo.url) {return git_id(p.repo)}
  if p.registry {return "registry"}
  return "path"
}
fn refreshing(g:Graph,name:str) -> int {
  return g.update && (!len(g.target) || same(g.target,name))
}
fn lock_text(g:Graph) -> Bytes {
  mut b=bytes(256)
  add(b,"format = 1");byte(b,10)
  entry(b,"rush",rush_version())
  entry(b,"manifest",hash(g.items[0].manifest))
  for i in irange(0,g.count-1) {
    let p=g.order[i]
    byte(b,10);add(b,"[[package]]");byte(b,10)
    entry(b,"name",p.name)
    entry(b,"version",p.ver)
    entry(b,"source",origin(p))
    if len(p.repo.url) {entry(b,"commit",p.repo.rev)}
    entry(b,"sha256",p.digest)
  }
  return b
}
fn lock_value(mut c:Cursor,key:str) -> str {
  if !same(key,word(c)) || !take(c,61) {c.bad=1;return ""}
  let s=quoted(c)
  if !finish(c) {c.bad=1}
  return s
}
fn load_pins(mut g:Graph,b:Bytes) -> int {
  if b.bad || b.n>262144 {return 0}
  mut c=cursor(b)
  if !same(word(c),"format") || !take(c,61) || !take(c,49) || !finish(c) {return 0}
  if version(lock_value(c,"rush"))<0 || len(lock_value(c,"manifest"))!=64 {return 0}
  while c.i<b.n && !c.bad {
    if !finish(c) {
      if !take(c,91) || !take(c,91) || !same(word(c),"package") {return 0}
      if !take(c,93) || !take(c,93) || !finish(c) {return 0}
      let name=lock_value(c,"name")
      let v=lock_value(c,"version")
      let from=lock_value(c,"source")
      mut rev=""
      if begins(from,"git+") {
        rev=lock_value(c,"commit")
        if !hex_id(rev) {return 0}
      } else if !same(from,"registry") && !same(from,"path") {return 0}
      let sha=lock_value(c,"sha256")
      if !valid_name(name) || version(v)<0 {return 0}
      if len(sha)!=64 || g.np>=255 || pin(g,name)>=0 {return 0}
      g.pins[g.np]=Pin{name:name,ver:v,source:from,digest:sha,rev:rev}
      g.np+=1
    }
  }
  return !c.bad
}
fn fingerprint(p:Package) -> str {
  // Fixed filenames and a digest for each byte stream avoid ambiguity.
  let a=hash(p.manifest)
  let b=hash(p.source)
  if len(a)!=64 || len(b)!=64 {return ""}
  return hash(data(cat(a,b)))
}
fn library(mut g:Graph,dir:str,mut d:Dependency,v:str) -> Package {
  mut p=manifest(dir)
  if len(p.problem) {return p}
  let expected=if len(d.repo.actual) {d.repo.actual} else {d.name}
  if !same(p.name,expected) || !same(p.kind,"lib") {return problem(p,cat("expected library ",expected))}
  p.name=d.name
  p.repo=d.repo
  if len(v) && !same(p.ver,v) {return problem(p,"registry version mismatch")}
  if !allows(d.range,version(p.ver)) {return problem(p,join(p.ver," does not match ",d.req))}
  if !dir_exists_for_source(dir) {return problem(p,"invalid src directory")}
  p.source=read_file(path(dir,"src/lib.r"))
  if p.source.bad {return problem(p,"cannot read src/lib.r")}
  p.digest=fingerprint(p)
  if len(p.digest)!=64 {return problem(p,"failed to hash sources")}
  if len(p.repo.url) {
    let k=pin(g,d.name)
    if k>=0 && same(g.pins[k].source,origin(p)) && same(g.pins[k].rev,p.repo.rev) && !same(g.pins[k].digest,p.digest) {
      g.fatal=1
      return problem(p,"Git contents differ from Rush.lock")
    }
  }
  if len(v) {
    p.registry=1
    for i in irange(0,p.n) {
      if len(p.deps[i].local) {return problem(p,"registry library contains a path dependency")}
    }
    let k=pin(g,d.name)
    if k>=0 && same(g.pins[k].source,"registry") && same(g.pins[k].ver,v) && !same(g.pins[k].digest,p.digest) {
      g.fatal=1
      return problem(p,"SHA-256 differs from Rush.lock")
    }
    if !same(string(read_file(path(dir,"sha256"))),p.digest) {
      g.fatal=1
      return problem(p,"registry SHA-256 mismatch")
    }
  }
  return p
}
fn dir_exists_for_source(root:str) -> int {return dir(path(root,"src"))}
struct Releases {values:i64_buf,n:int}
fn releases(directory:str,r:Range) -> Releases {
  mut list=Releases{values:i64_buf(0),n:0}
  if !dir(directory) {return list}
  mut buf=u8_buf(131072)
  let size=io_listdir(directory,buf)
  if size<0 {list.n= -1;return list}
  list.values=i64_buf(size/3+1)
  mut i=0
  while i<size {
    i+=1
    let start=i
    while i<size && buf[i] {i+=1}
    let name=io_string(buf,start,i-start)
    let v=version(name)
    if v>=0 && allows(r,v) && dir(path(directory,name)) {
      mut j=list.n
      while j>0 && v>list.values[j-1] {
        list.values[j]=list.values[j-1]
        j-=1
      }
      list.values[j]=v
      list.n+=1
    }
    i+=1
  }
  return list
}
fn visit(mut g:Graph,mut p:Package,chain:str) -> int {
  if p.visit==2 {return 1}
  let trace=cat(chain,p.name)
  if p.visit==1 {return reject(g,cat("dependency cycle: ",trace))}
  p.visit=1
  for i in irange(0,p.n) {
    let index=node(g,p.deps[i].name)
    if index<0 || !visit(g,g.items[index],cat(trace," -> ")) {return 0}
  }
  p.visit=2
  g.order[g.count]=p
  g.count+=1
  return 1
}
fn solve(mut g:Graph) -> int {
  g.steps+=1
  if g.steps>2048 {g.fatal=1;return reject(g,"dependency search limit exceeded")}
  mut owner= -1
  mut edge= -1
  for i in irange(0,g.n) {
    mut p=g.items[i]
    p.visit=0
    for j in irange(0,p.n) {
      let d=p.deps[j]
      let k=node(g,d.name)
      if k<0 {
        if owner<0 {owner=i;edge=j}
      } else {
        let other=g.items[k]
        if k==0 {return reject(g,join("dependency cycle through ",p.name,cat(" -> ",d.name)))}
        if !allows(d.range,version(other.ver)) {
          return reject(g,join(p.name," requires ",join(d.name,"@",join(d.req,", found ",other.ver))))
        }
        if len(d.repo.url) {
          if !same(git_id(d.repo),origin(other)) || !same(d.repo.actual,other.repo.actual) {
            return reject(g,cat("different Git sources for ",cat(d.name,", use --as")))
          }
        } else if len(d.local) {
          if other.registry || len(other.repo.url) || !same(io_realpath(path(p.dir,d.local)),other.dir) {
            return reject(g,cat("conflicting sources for ",d.name))
          }
        } else if !other.registry {return reject(g,cat("conflicting sources for ",d.name))}
      }
    }
  }
  if owner<0 {
    g.count=0
    return visit(g,g.items[0],"")
  }
  if g.n==len(g.items) {return reject(g,"package limit exceeded")}
  mut base=g.items[owner]
  mut dep=base.deps[edge]
  if len(dep.repo.url) {
    mut s=dep.repo
    if (base.registry || (len(base.repo.url) && !begins(base.repo.url,"file:///"))) && begins(s.url,"file:///") {
      return reject(g,"remote dependencies may not use local Git paths")
    }
    let index=pin(g,dep.name)
    mut wanted=""
    if !refreshing(g,dep.name) && index>=0 && same(g.pins[index].source,git_id(s)) {wanted=g.pins[index].rev}
    if !len(s.folder) && !checkout(s,wanted,g.offline,0) {return reject(g,s.problem)}
    mut lib=library(g,s.folder,dep,"")
    if len(lib.problem) {return reject(g,lib.problem)}
    g.items[g.n]=lib
    g.n+=1
    return solve(g)
  }
  if len(dep.local) {
    if len(base.repo.url) {return reject(g,"Git packages cannot refer to external path dependencies")}
    let location=io_realpath(path(base.dir,dep.local))
    if !len(location) {return reject(g,cat("missing dependency path ",dep.local))}
    mut local=library(g,location,dep,"")
    if len(local.problem) {return reject(g,local.problem)}
    g.items[g.n]=local
    g.n+=1
    return solve(g)
  }
  let folder=path(g.registry,dep.name)
  mut list=releases(folder,dep.range)
  if list.n<0 {return reject(g,cat("cannot read registry ",folder))}
  if !list.n {return reject(g,join("no release for ",dep.name,cat("@",dep.req)))}
  let id=pin(g,dep.name)
  if !refreshing(g,dep.name) && id>=0 && same(g.pins[id].source,"registry") {
    let pinned=version(g.pins[id].ver)
    if allows(dep.range,pinned) {
      mut at= -1
      for t in irange(0,list.n) {if list.values[t]==pinned {at=t}}
      if at<0 {return reject(g,cat("locked version unavailable for ",dep.name))}
      while at>0 {list.values[at]=list.values[at-1];at-=1}
      list.values[0]=pinned
    }
  }
  let n=g.n
  for j in irange(0,list.n) {
    let v=display(list.values[j])
    mut next=library(g,path(folder,v),dep,v)
    if len(next.problem) {g.problem=next.problem}
    else {
      g.items[n]=next
      g.n=n+1
      if solve(g) {return 1}
      g.n=n
    }
    if g.fatal {return 0}
  }
  return 0
}
