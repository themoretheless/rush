// Keep the compiler, its static library and startup object together.
// Package manifests never supply linker arguments, commands or permissions.
fn registry() -> str {
  let explicit=io_env("RUSH_REGISTRY")
  if len(explicit) {return explicit}
  let home=rush_home()
  if !len(home) {return ""}
  return path(home,"registry")
}
fn initialize(target:str,name:str,lib:int) -> int {
  if !valid_name(name) {return fail("choose a package identifier of 1 to 64 letters, digits or underscores")}
  if !dir(target) {return fail(cat("missing directory ",target))}
  let mf=path(target,"Rush.toml")
  let src=path(target,"src")
  let tests=path(target,"tests")
  if io_stat(mf,1)!= -2 {return fail("Rush.toml already exists")}
  if !ensure(src) || !ensure(tests) {return fail("cannot create src and tests directories")}
  let kind=if lib {"lib"} else {"bin"}
  let main=path(src,if lib {"lib.r"} else {"main.r"})
  if io_stat(main,1)!= -2 && !regular(main) {return fail(cat("expected regular source file ",main))}
  let body=if lib {join("fn ",name,"_answer() -> int {return 42}")} else {"use math
length3(vec3(2,3,6))"}
  let test=if lib {cat(name,"_answer()!=42")} else {"use math
length3(vec3(2,3,6))!=7.0"}
  if io_stat(main,1)== -2 && !create(main,data(cat(body,"
"))) {return fail(cat("cannot create ",main))}
  let check=path(tests,"test.r")
  if io_stat(check,1)== -2 && !create(check,data(cat(test,"
"))) {return fail(cat("cannot create ",check))}
  let ignore=path(target,".gitignore")
  if io_stat(ignore,1)== -2 && !create(ignore,data("/.rush/
")) {return fail("cannot create .gitignore")}
  if !create(mf,new_manifest(name,kind)) {return fail(cat("cannot create ",mf))}
  line(1,join("Created ",name," 0.1.0"))
  return 0
}
fn find_project() -> str {
  mut root=io_realpath(".")
  while len(root)>1 {
    if io_stat(path(root,"Rush.toml"),1)!= -2 {return root}
    root=parent(root)
  }
  return ""
}
fn add_package(mut p:Package) -> Package {
  if same(io_arg(1),"--path") && io_argc()==3 {
    let dir=io_arg(2)
    let raw=data(dir)
    if !raw.n || raw.data[0]==47 {return problem(p,"use a path relative to Rush.toml")}
    for i in irange(0,raw.n) {
      if raw.data[i]<32 || raw.data[i]==34 || raw.data[i]==92 {return problem(p,"unsupported path")}
    }
    mut other=manifest(path(p.dir,dir))
    if len(other.problem) {return other}
    return set_dep(p,dep(other.name,cat("^",other.ver),dir),0)
  }
  if io_argc()!=2 {return problem(p,"expected add NAME@VERSION or add --path DIR")}
  let spec=data(io_arg(1))
  mut i=0
  while i<spec.n && spec.data[i]!=64 {i+=1}
  let name=io_string(spec.data,0,i)
  if !valid_name(name) {return problem(p,"invalid dependency name")}
  mut req=""
  if i<spec.n {req=io_string(spec.data,i+1,spec.n-i-1)}
  else {
    let list=releases(path(registry(),name),Range{min:0,max:1000000000000000000})
    if list.n<1 {return problem(p,cat("no releases for ",name))}
    req=cat("^",display(list.values[0]))
  }
  if requirement(req).min<0 {return problem(p,cat("invalid requirement ",req))}
  return set_dep(p,dep(name,req,""),0)
}
fn save_project(p:Package,old:Bytes,lock:Bytes,prior:Bytes,changed:int) -> int {
  let f=path(p.dir,"Rush.toml")
  let l=path(p.dir,"Rush.lock")
  if !same(hash(read_file(f)),hash(old)) {return fail("Rush.toml changed during resolution")}
  if changed && !replace(f,p.manifest) {return fail("cannot save Rush.toml")}
  if !same(hash(prior),hash(lock)) && !replace(l,lock) {
    if changed && !replace(f,old) {return fail("could not restore Rush.toml after write failure")}
    return fail("cannot save Rush.lock")
  }
  return 0
}
fn show_tree(g:Graph) -> int {
  for i in irange(0,g.n) {
    let p=g.items[i]
    line(1,join(p.name," ",p.ver))
    for j in irange(0,p.n) {
      let d=p.deps[j]
      let q=g.items[node(g,d.name)]
      let from=if len(q.repo.rev) {join(q.repo.ref," ",q.repo.rev)} else {origin(q)}
      line(1,join("  -> ",q.name,join(" ",q.ver,cat(" ",from))))
    }
  }
  return 0
}
fn publish(g:Graph) -> int {
  let p=g.items[0]
  if !same(p.kind,"lib") {return fail("only libraries can be published")}
  for i in irange(0,p.n) {
    if len(p.deps[i].local) {return fail("publish dependencies first and replace path requirements")}
  }
  if !len(g.registry) {return fail("set RUSH_REGISTRY or HOME")}
  if !len(io_env("RUSH_REGISTRY")) && !ensure(parent(g.registry)) {return fail("cannot create registry parent")}
  let root=path(g.registry,p.name)
  if !ensure(g.registry) || !ensure(root) {return fail(cat("cannot create registry ",g.registry))}
  let target=path(root,p.ver)
  if io_stat(target,1)!= -2 {return fail(cat("version already exists at ",target))}
  let digest=fingerprint(p)
  let temp=temporary(target)
  if !len(digest) || io_mkdir(temp) {return fail("cannot stage library")}
  let mf=path(temp,"Rush.toml")
  let dir=path(temp,"src")
  let src=path(dir,"lib.r")
  let check=path(temp,"sha256")
  if create(mf,p.manifest) && ensure(dir) && create(src,p.source) &&
     create(check,data(digest)) && !io_rename(temp,target) {
    line(1,cat("Published locally to ",target))
    return 0
  }
  io_unlink(check);io_unlink(src);io_rmdir(dir);io_unlink(mf);io_rmdir(temp)
  return fail("cannot publish package")
}
struct Options {
  io:int,status:int,locked:int,args:int,offline:int,lib:int,
  repo:Git,alias:str,value:str,error:str
}
fn compile(b:Bundle,build:str,bin:str,opt:Options,check:int) -> int {
  let source=path(build,"program.r")
  if !replace(source,b.code) {return fail("cannot write combined program")}
  let assembly=temporary(path(build,"program.s"))
  let errors=temporary(path(build,"compiler.log"))
  mut cmd=bytes(128)
  arg(cmd,tool("rush-asm"))
  if opt.io {arg(cmd,"--io")}
  if opt.status {arg(cmd,"--status")}
  if check {arg(cmd,"--check")} else {arg(cmd,"--emit-asm")}
  arg(cmd,source)
  let err=io_open(errors,2)
  if err<0 {return fail("cannot capture diagnostics")}
  mut out= -1
  if !check {
    out=io_open(assembly,2)
    if out<0 {io_close(err);io_unlink(errors);return fail("cannot create assembly file")}
  }
  let result=execute(cmd,out,err)
  io_close(err)
  if out>=0 {io_close(out)}
  let log=read_file(errors)
  io_unlink(errors)
  if result {
    diagnostic(b,log)
    write(2,log)
    if !check {io_unlink(assembly)}
    return result
  }
  if check {return 0}
  let temp=temporary(bin)
  mut linker=bytes(256)
  arg(linker,"/usr/bin/clang")
  arg(linker,"-arch");arg(linker,"arm64")
  arg(linker,"-Wl,-dead_strip")
  arg(linker,"-x");arg(linker,"assembler");arg(linker,assembly)
  arg(linker,"-x");arg(linker,"none")
  arg(linker,tool("obj/aot_main.o"));arg(linker,tool("librush_asm.a"))
  arg(linker,"-o");arg(linker,temp)
  let code=execute(linker,-1,-1)
  io_unlink(assembly)
  if code || io_rename(temp,bin) {io_unlink(temp);return fail("link failed")}
  return 0
}
