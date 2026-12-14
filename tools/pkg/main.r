fn help() -> int {
  line(1,cat("Rush ",rush_version()))
  return !line(1,"  rush new [--lib] DIR                 Create a project
  rush init [--lib] [NAME]             Initialize the current directory
  rush add NAME[@VERSION]              Add a local registry release
  rush add --path DIR                  Add a local library
  rush add [--git] URL [--as ALIAS]    Import a Git library directly
  rush remove NAME                     Remove a direct dependency
  rush lock | tree | update [NAME]     Resolve, inspect or refresh pins
  rush version [patch|minor|major|X.Y.Z]
  rush publish                         Publish to the local registry
  rush check | test | build | run [-- ARGS...]
  rush build [--git] URL               Build a Git project in the cache
  rush --version | -e EXPR | FILE.r    Compiler and standalone scripts

Git options: --branch NAME | --tag TAG | --rev FULL_SHA, --subdir DIR
Project options: --locked, --offline, --io, --status
Cache and local registry: RUSH_HOME and RUSH_REGISTRY")
}
fn parse_args(cmd:str) -> Options {
  let s=git("","","")
  let opt=Options{io:0,status:0,locked:0,args:io_argc(),offline:0,lib:0,
    repo:s,alias:"",value:"",error:""}
  mut i=1
  while i<io_argc() {
    let x=io_arg(i)
    i+=1
    if same(x,"--") && same(cmd,"run") {opt.args=i;break}
    if same(x,"--locked") {opt.locked=1}
    else if same(x,"--offline") {opt.offline=1}
    else if same(x,"--io") {opt.io=1}
    else if same(x,"--status") {opt.status=1}
    else if same(x,"--lib") && (same(cmd,"init") || same(cmd,"new")) {opt.lib=1}
    else if same(x,"--path") && same(cmd,"add") && io_argc()==3 && i==2 {opt.value=io_arg(i);i+=1}
    else if begins(x,"--") {
      let v=io_arg(i);i+=1
      if !len(v) || begins(v,"--") {opt.error=cat("missing value for ",x);return opt}
      if same(x,"--git") && !len(s.url) {s.url=v}
      else if same(x,"--branch") && !len(s.ref) {s.ref=cat("refs/heads/",v)}
      else if same(x,"--tag") && !len(s.ref) {s.ref=cat("refs/tags/",v)}
      else if same(x,"--rev") && !len(s.ref) && hex_id(v) {s.ref=v}
      else if same(x,"--as") && !len(opt.alias) && same(cmd,"add") && valid_name(v) {opt.alias=v}
      else if same(x,"--subdir") && !len(s.sub) {s.sub=v}
      else {opt.error=cat("invalid or repeated option ",x);return opt}
    } else if !len(opt.value) {opt.value=x}
    else {opt.error=cat("unexpected argument ",x);return opt}
  }
  if !len(s.url) && !same(io_arg(1),"--path") && len(opt.value) &&
     (is_url(opt.value) || ((same(cmd,"add") || same(cmd,"build")) && dir(path(opt.value,".git")))) {
    s.url=opt.value;opt.value=""
  }
  if len(s.url) {
    if len(opt.value) || !(same(cmd,"add") || same(cmd,"build") || same(cmd,"check") || same(cmd,"run") || same(cmd,"test")) {
      opt.error="unexpected Git source";return opt
    }
    if !is_url(s.url) {
      let local=io_realpath(s.url)
      if !dir(local) {opt.error="expected Git URL or repository directory";return opt}
      s.url=cat("file://",local)
    }
    if !len(s.ref) {s.ref="HEAD"}
    if !valid_git(s) {opt.error="invalid Git source or revision"}
  } else if len(s.ref) || len(s.sub) || len(opt.alias) {opt.error="Git options require a URL"}
  return opt
}
fn add_git(p:Package,opt:Options) -> Package {
  let s=opt.repo
  if !checkout(s,"",opt.offline,0) {return problem(p,s.problem)}
  let source=manifest(s.folder)
  if len(source.problem) {return source}
  mut name=source.name
  if len(opt.alias) {s.actual=name;name=opt.alias}
  let d=dep(name,"*","")
  d.repo=s
  let next=set_dep(p,d,0)
  if !len(next.problem) {
    let selected=next.deps[lookup(next,name)]
    selected.repo=s
  }
  return next
}
fn project(cmd:str,opt:Options,root:str,remote:int) -> int {
  let original=manifest(root)
  if len(original.problem) {return fail(original.problem)}
  mut p=original
  mut changed=0
  let test=same(cmd,"test")
  let run=same(cmd,"run")
  let build=same(cmd,"build")
  let check=same(cmd,"check")
  let pub=same(cmd,"publish")
  let update=same(cmd,"update")
  if remote {p.repo=opt.repo}
  if opt.locked && (same(cmd,"add") || same(cmd,"remove") || update || (same(cmd,"version") && len(opt.value))) {
    return fail("--locked prevents dependency or version edits")
  }
  if same(cmd,"add") {
    if len(opt.repo.url) {p=add_git(original,opt)} else {p=add_package(original)}
    changed=1
  } else if same(cmd,"remove") && valid_name(opt.value) {
    p=set_dep(original,dep(opt.value,"",""),1)
    changed=1
  } else if same(cmd,"version") {
    if !len(opt.value) {line(1,join(p.name," ",p.ver));return 0}
    p=set_version(original,opt.value)
    changed=1
  } else if !update && (len(opt.value) || !(test || run || build || check || pub || same(cmd,"tree") || same(cmd,"lock"))) {
    return fail("invalid command or argument, see rush --help")
  }
  if len(p.problem) {return fail(p.problem)}
  let work=path(root,".rush")
  if !ensure(work) {return fail("cannot create .rush")}
  let guard=io_open(path(work,"lock"),1)
  if guard<0 {return fail("another build is using this project")}
  let g=graph(p,registry(),update)
  g.offline=opt.offline
  if update {g.target=opt.value}
  let lock_path=path(root,"Rush.lock")
  let old=read_file(lock_path)
  if io_stat(lock_path,1)!= -2 {
    if !load_pins(g,old) {return fail("invalid Rush.lock")}
  } else if opt.locked {return fail("missing Rush.lock")}
  if !solve(g) {return fail(g.problem)}
  if update && len(g.target) && node(g,g.target)<1 {return fail("unknown update target")}
  let lock=lock_text(g)
  if lock.bad {return fail("cannot generate Rush.lock")}
  if opt.locked && !same(hash(lock),hash(old)) {return fail("Rush.lock would change")}
  if test || run || build || check || pub {
    let lib=same(p.kind,"lib")
    if run && lib {return fail("a library has no executable entry point")}
    let b=bundle(g,test)
    if len(b.problem) {return fail(b.problem)}
    let output=path(work,if lib && !test {"lib"} else {"bin"})
    if !ensure(output) {return fail("cannot create output directory")}
    let bin=path(output,if test {"test-bin"} else {p.name})
    if test {opt.status=1}
    let code=compile(b,work,bin,opt,check || pub || (lib && !test))
    if code {return code}
    if build && lib && !replace(cat(bin,".r"),b.code) {return fail("could not write library bundle")}
    if save_project(p,original.manifest,lock,old,changed) {return 1}
    if pub {return publish(g)}
    if build {line(1,if lib {cat(bin,".r")} else {bin})}
    if check {line(1,cat("Checked ",p.name))}
    if test || run {
      let args=bytes(128)
      arg(args,bin)
      for i in irange(opt.args,io_argc()) {arg(args,io_arg(i))}
      io_close(guard)
      let result=execute(args,-1,-1)
      if test && !result {line(1,cat("Tests passed for ",p.name))}
      return result
    }
    return 0
  }
  if save_project(p,original.manifest,lock,old,changed) {return 1}
  return show_tree(g)
}
fn cli() -> int {
  let cmd=io_arg(0)
  if !len(cmd) || same(cmd,"help") || same(cmd,"--help") || same(cmd,"-h") {return help()}
  if same(cmd,"--version") || same(cmd,"-V") {line(1,cat("rush ",rush_version()));return 0}
  if begins(cmd,"-") || ends(cmd,".r") {return forward(0)}
  let opt=parse_args(cmd)
  if len(opt.error) {return fail(opt.error)}
  if same(cmd,"new") {
    let name=infer_name(git(opt.value,"",""))
    if !valid_name(name) {return fail("expected new DIR with a valid identifier")}
    if io_mkdir(opt.value) {return fail("cannot create a new project directory")}
    return initialize(opt.value,name,opt.lib)
  }
  if same(cmd,"init") {
    let root=io_realpath(".")
    let name=if len(opt.value) {opt.value} else {infer_name(git(root,"",""))}
    return initialize(root,name,opt.lib)
  }
  if len(opt.repo.url) && !same(cmd,"add") {
    if !checkout(opt.repo,"",opt.offline,1) {return fail(opt.repo.problem)}
    line(2,join("Resolved ",opt.repo.ref,cat(" ",opt.repo.rev)))
    return project(cmd,opt,opt.repo.folder,1)
  }
  let root=find_project()
  if !len(root) {
    if same(cmd,"version") && io_argc()==1 {line(1,cat("rush ",rush_version()));return 0}
    return fail("no Rush.toml found, run rush init")
  }
  return project(cmd,opt,root,0)
}
cli()
