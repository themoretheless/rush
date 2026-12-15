// Git is a source, not a publication step. Use an isolated bare object
// store. Read only package files with cat-file. Never checkout, source a
// shell script, update a submodule or execute a package during resolution.
struct Git {url:str,ref:str,sub:str,actual:str,rev:str,folder:str,problem:str}
fn git(url:str,ref:str,sub:str) -> Git {
  return Git{url:url,ref:ref,sub:sub,actual:"",rev:"",folder:"",problem:""}
}
fn begins(s:str,prefix:str) -> int {
  if len(s)<len(prefix) {return 0}
  let b=data(s)
  return u8_eq(b.data,0,len(prefix),prefix)
}
fn ends(s:str,suffix:str) -> int {
  if len(s)<len(suffix) {return 0}
  let b=data(s)
  return u8_eq(b.data,b.n-len(suffix),len(suffix),suffix)
}
fn drop(s:str,n:int) -> str {
  let b=data(s)
  return io_string(b.data,n,b.n-n)
}
fn hex_id(s:str) -> int {
  if len(s)!=40 {return 0}
  let b=data(s)
  for i in irange(0,b.n) {
    let x=b.data[i]
    if !digit(x) && !(x>=97 && x<=102) {return 0}
  }
  return 1
}
fn is_url(s:str) -> int {
  return begins(s,"https://") || begins(s,"ssh://") || begins(s,"git@") || begins(s,"file:///")
}
fn valid_url(s:str) -> int {
  if !is_url(s) || len(s)>2048 {return 0}
  let b=data(s)
  let local=begins(s,"file:///")
  let web=begins(s,"https://")
  for i in irange(0,b.n) {
    let c=b.data[i]
    if c<32 || c==127 || c==34 || c==92 || c==35 || c==63 {return 0}
    if (!local && c==32) || (web && c==64) {return 0}
  }
  return 1
}
fn component_path(s:str) -> int {
  let b=data(s)
  if !b.n || b.n>512 || b.data[0]==45 || b.data[b.n-1]==47 {return 0}
  for i in irange(0,b.n) {
    let c=b.data[i]
    if c==47 && (!i || b.data[i-1]==47) {return 0}
    if c==46 && (!i || b.data[i-1]==46 || b.data[i-1]==47) {return 0}
    if !letter(c) && !digit(c) && c!=45 && c!=46 && c!=47 && c!=43 {return 0}
  }
  return 1
}
fn valid_git(s:Git) -> int {
  if !valid_url(s.url) || (len(s.sub) && !component_path(s.sub)) {return 0}
  if same(s.ref,"HEAD") || hex_id(s.ref) {return 1}
  if begins(s.ref,"refs/heads/") {return component_path(drop(s.ref,11))}
  if begins(s.ref,"refs/tags/") {return component_path(drop(s.ref,10))}
  return 0
}
fn git_id(s:Git) -> str {
  return join("git+",s.url,join("#",s.ref,cat("#",s.sub)))
}
fn infer_name(s:Git) -> str {
  mut name=basename(s.url)
  if ends(name,".git") {name=io_string(data(name).data,0,len(name)-4)}
  if len(s.sub) {name=basename(s.sub)}
  mut b=data(name)
  for i in irange(0,b.n) {if b.data[i]==45 || b.data[i]==46 {b.data[i]=95}}
  return string(b)
}
fn rush_home() -> str {
  let forced=io_env("RUSH_HOME")
  if len(forced) {return forced}
  let home=io_env("HOME")
  if !len(home) {return ""}
  return path(home,".rush")
}
fn git_cmd(root:str) -> Bytes {
  mut b=bytes(256)
  arg(b,"/usr/bin/git")
  arg(b,"-c");arg(b,"core.hooksPath=/dev/null")
  arg(b,"-c");arg(b,"protocol.ext.allow=never")
  arg(b,"-c");arg(b,"gc.auto=0")
  arg(b,"-C");arg(b,root)
  return b
}
fn capture(cmd:Bytes,dest:str,quiet:int) -> int {
  let tmp=temporary(dest)
  let out=io_open(tmp,2)
  if out<0 {return 0}
  mut error= -1
  let log=cat(tmp,".err")
  if quiet {error=io_open(log,2)}
  let code=execute(cmd,out,error)
  let closed=io_close(out)
  if error>=0 {io_close(error);io_unlink(log)}
  if !code && !closed && !io_rename(tmp,dest) {return 1}
  io_unlink(tmp)
  return 0
}
fn commit_id(bare:str,ref:str) -> str {
  mut cmd=git_cmd(bare)
  arg(cmd,"rev-parse");arg(cmd,"--verify");arg(cmd,"--quiet")
  arg(cmd,cat(ref,"^{commit}"))
  let dest=path(parent(bare),"resolved")
  if !capture(cmd,dest,1) {return ""}
  let b=read_file(dest)
  io_unlink(dest)
  if b.n!=41 || b.data[40]!=10 {return ""}
  return io_string(b.data,0,40)
}
fn fetch(bare:str,s:Git,want:str,offline:int) -> str {
  let track=cat("refs/rush/",hash(data(s.ref)))
  mut target=want
  if hex_id(s.ref) {
    if len(want) && !same(want,s.ref) {return ""}
    target=s.ref
  }
  if len(target) {
    if !hex_id(target) {return ""}
    if same(commit_id(bare,target),target) {return target}
  }
  if offline {
    if len(target) {return ""}
    return commit_id(bare,track)
  }
  let requested=if len(target) {target} else {s.ref}
  let dst=if len(target) {cat("refs/rush/",target)} else {track}
  mut cmd=git_cmd(bare)
  arg(cmd,"fetch");arg(cmd,"--quiet");arg(cmd,"--no-tags")
  arg(cmd,"--no-recurse-submodules");arg(cmd,"--depth=1")
  arg(cmd,"--");arg(cmd,s.url);arg(cmd,join("+",requested,cat(":",dst)))
  if execute(cmd,-1,-1) {return ""}
  let id=commit_id(bare,dst)
  if len(target) && !same(id,target) {return ""}
  return id
}
fn blob(bare:str,s:Git,file:str,dest:str) -> int {
  let key=if len(s.sub) {path(s.sub,file)} else {file}
  mut cmd=git_cmd(bare)
  arg(cmd,"cat-file");arg(cmd,"blob");arg(cmd,join(s.rev,":",key))
  return capture(cmd,dest,1)
}
fn snapshot(cache:str,mut s:Git,want:str,offline:int,root:int) -> str {
  let bare=path(cache,"repo.git")
  if !dir(bare) {
    if offline {return "repository missing from offline cache"}
    mut cmd=git_cmd(cache)
    arg(cmd,"init");arg(cmd,"--quiet");arg(cmd,"--bare");arg(cmd,"repo.git")
    if execute(cmd,-1,-1) {return "cannot initialize Git cache"}
  }
  s.rev=fetch(bare,s,want,offline)
  if !hex_id(s.rev) {return join("cannot resolve Git revision ",s.ref,cat(" in ",s.url))}
  let key=hash(data(join(s.rev,"/",s.sub)))
  s.folder=path(cache,key)
  let src=path(s.folder,"src")
  if !ensure(s.folder) || !ensure(src) {return "cannot prepare package directory"}
  let mf=path(s.folder,"Rush.toml")
  let lib=path(src,"lib.r")
  if !blob(bare,s,"Rush.toml",mf) {
    let name=infer_name(s)
    if !valid_name(name) {return "repository needs Rush.toml or a valid package identifier"}
    if !replace(mf,new_manifest(name,"lib")) {return "cannot create inferred manifest"}
    if !blob(bare,s,"src/lib.r",lib) && !blob(bare,s,"lib.r",lib) {
      return "expected Rush.toml, src/lib.r or lib.r at this revision"
    }
  } else {
    let p=manifest(s.folder)
    if len(p.problem) {return p.problem}
    let file=if same(p.kind,"lib") {"src/lib.r"} else {"src/main.r"}
    if !blob(bare,s,file,path(s.folder,file)) {return cat("missing tracked file ",file)}
  }
  if root {
    let lock=path(s.folder,"Rush.lock")
    // When Git has no lockfile, keep the one generated for this exact
    // commit and subdirectory so a second build can use --offline --locked.
    blob(bare,s,"Rush.lock",lock)
    if ensure(path(s.folder,"tests")) {blob(bare,s,"tests/test.r",path(s.folder,"tests/test.r"))}
  }
  return ""
}
fn checkout(mut s:Git,want:str,offline:int,root:int) -> int {
  if !valid_git(s) {s.problem="invalid Git URL, branch, tag, full commit ID or subdirectory";return 0}
  let home=rush_home()
  let store=path(home,"git")
  let cache=path(store,hash(data(s.url)))
  if !len(home) || !ensure(home) || !ensure(store) || !ensure(cache) {
    s.problem="cannot create Rush Git cache";return 0
  }
  let fd=io_open(path(cache,"lock"),1)
  if fd<0 {s.problem="Git cache busy";return 0}
  s.problem=snapshot(cache,s,want,offline,root)
  io_close(fd)
  return !len(s.problem)
}
