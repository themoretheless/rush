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
  rush test [list|plugins|init] [OPTS...]  Multi-framework tests (tests)
  rush bench [OPTS...]                     BDN benchmarks & regression gate
  rush hub | dev | up | dashboard [--port N] Rush Hub local orchestrator & dashboards
  rush build [--git] URL               Build a Git project in the cache
  rush --version | -e EXPR | FILE.r    Compiler and standalone scripts

Git options: --branch NAME | --tag TAG | --rev FULL_SHA, --subdir DIR
Project options: --locked, --offline, --io, --status
Cache and local registry: RUSH_HOME and RUSH_REGISTRY")
}
fn parse_args(cmd:str) -> Options {
  mut s=git("","","")
  mut opt=Options{io:0,status:0,locked:0,args:io_argc(),offline:0,lib:0,
    repo:git("","",""),alias:"",value:"",error:""}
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
  opt.repo=s
  return opt
}
fn add_git(mut p:Package,mut opt:Options) -> Package {
  mut s=opt.repo
  if !checkout(s,"",opt.offline,0) {return problem(p,s.problem)}
  mut source=manifest(s.folder)
  if len(source.problem) {return source}
  mut name=source.name
  if len(opt.alias) {s.actual=name;name=opt.alias}
  mut d=dep(name,"*","")
  d.repo=s
  mut next=set_dep(p,d,0)
  if !len(next.problem) {
    mut selected=next.deps[lookup(next,name)]
    selected.repo=d.repo
  }
  return next
}
fn project(cmd:str,mut opt:Options,root:str,remote:int) -> int {
  mut p=manifest(root)
  if len(p.problem) {return fail(p.problem)}
  let orig_manifest=p.manifest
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
    if len(opt.repo.url) {p=add_git(p,opt)} else {p=add_package(p)}
    changed=1
  } else if same(cmd,"remove") && valid_name(opt.value) {
    p=set_dep(p,dep(opt.value,"",""),1)
    changed=1
  } else if same(cmd,"version") {
    if !len(opt.value) {line(1,join(p.name," ",p.ver));return 0}
    p=set_version(p,opt.value)
    changed=1
  } else if !update && (len(opt.value) || !(test || run || build || check || pub || same(cmd,"tree") || same(cmd,"lock"))) {
    return fail("invalid command or argument, see rush --help")
  }
  if len(p.problem) {return fail(p.problem)}
  let work=path(root,".rush")
  if !ensure(work) {return fail("cannot create .rush")}
  let guard=io_open(path(work,"lock"),1)
  if guard<0 {return fail("another build is using this project")}
  mut g=graph(p,registry(),update)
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
    if save_project(p,orig_manifest,lock,old,changed) {return 1}
    if pub {return publish(g)}
    if build {line(1,if lib {cat(bin,".r")} else {bin})}
    if check {line(1,cat("Checked ",p.name))}
    if test || run {
      mut args=bytes(128)
      arg(args,bin)
      for i in irange(opt.args,io_argc()) {arg(args,io_arg(i))}
      io_close(guard)
      let result=execute(args,-1,-1)
      if test && !result {line(1,cat("Tests passed for ",p.name))}
      return result
    }
    return 0
  }
  if save_project(p,orig_manifest,lock,old,changed) {return 1}
  return show_tree(g)
}
fn find_airbug_bin() -> str {
  let c1=tool("tests")
  let m1=io_stat(c1,1)&61440
  if m1==32768 || m1==40960 {return c1}
  let c2="/Users/themoretheless/Documents/Sources/tokenizer/tools/tests/build/tests"
  let m2=io_stat(c2,1)&61440
  if m2==32768 || m2==40960 {return c2}
  return ""
}
fn forward_airbug(subcmd:str) -> int {
  let bin=find_airbug_bin()
  if !len(bin) {return fail("tests runner not found; build tools/tests first")}
  mut args=bytes(256)
  arg(args,bin)
  mut start=1
  if len(subcmd) {
    if io_argc()>1 && (same(io_arg(1),"list") || same(io_arg(1),"plugins") || same(io_arg(1),"init") || same(io_arg(1),"help")) {
      arg(args,io_arg(1))
      start=2
    } else {
      arg(args,subcmd)
    }
  }
  for i in irange(start,io_argc()) {arg(args,io_arg(i))}
  return execute(args,-1,-1)
}
fn wants_airbug_test() -> int {
  for i in irange(1,io_argc()) {
    let a=io_arg(i)
    if same(a,"--engine") || same(a,"-e") || same(a,"--engines") || same(a,"--root") ||
       same(a,"--filter") || same(a,"-f") || same(a,"--group") || same(a,"-g") || same(a,"--platform") || same(a,"--tag") || same(a,"--retries") || same(a,"--jobs") || same(a,"-j") ||
       same(a,"--fail-fast") || same(a,"--junit") || same(a,"--json") || same(a,"--html") || same(a,"--allure") ||
       same(a,"--out") || same(a,"-o") || same(a,"--title") || same(a,"--update-snapshots") ||
       same(a,"--cmd") || same(a,"--config") || same(a,"-c") || same(a,"--profile") ||
       same(a,"-p") || same(a,"--plugin") || same(a,"--plugins") || same(a,"--reporter") ||
       same(a,"--reporters") || same(a,"--parser") || same(a,"--env") ||
       same(a,"--otlp-endpoint") || same(a,"--quiet") || same(a,"-q") ||
       same(a,"list") || same(a,"plugins") || same(a,"init") {
      return 1
    }
  }
  return !len(find_project())
}
fn find_rush_pkg_bin() -> str {
  let explicit=io_env("RUSH_PKG_BIN")
  if len(explicit) {
    let me=io_stat(explicit,1)&61440
    if me==32768 || me==40960 {return explicit}
  }
  let c1=tool("rush-pkg")
  let m1=io_stat(c1,1)&61440
  if m1==32768 || m1==40960 {return c1}
  let c2="/Users/themoretheless/Documents/Sources/rush/build/rush-pkg"
  let m2=io_stat(c2,1)&61440
  if m2==32768 || m2==40960 {return c2}
  let c3="/Users/themoretheless/Documents/Sources/rush/tools/rush-pkg/target/release/rush-pkg"
  let m3=io_stat(c3,1)&61440
  if m3==32768 || m3==40960 {return c3}
  let c4="/Users/themoretheless/Documents/Sources/rush/tools/rush-pkg/target/debug/rush-pkg"
  let m4=io_stat(c4,1)&61440
  if m4==32768 || m4==40960 {return c4}
  return ""
}
fn forward_rush_pkg(start:int) -> int {
  let bin=find_rush_pkg_bin()
  if !len(bin) {return fail("rush-pkg binary not found; set RUSH_PKG_BIN or build tools/rush-pkg")}
  mut args=bytes(256)
  arg(args,bin)
  for i in irange(start,io_argc()) {arg(args,io_arg(i))}
  return execute(args,-1,-1)
}
fn is_rush_pkg_cmd(cmd:str) -> int {
  return same(cmd,"sync") || same(cmd,"why") || same(cmd,"caps") ||
         same(cmd,"verify") || same(cmd,"check-semver") || same(cmd,"workspace") ||
         same(cmd,"release") || same(cmd,"build-plan") || same(cmd,"vendor") ||
         same(cmd,"gc") || same(cmd,"bundle") || same(cmd,"registry")
}
fn is_project_pkg_cmd(cmd:str) -> int {
  return same(cmd,"new") || same(cmd,"init") || same(cmd,"add") ||
         same(cmd,"update") || same(cmd,"publish") || same(cmd,"check") ||
         same(cmd,"build") || same(cmd,"run")
}
fn cli() -> int {
  let cmd=io_arg(0)
  if same(cmd,"doc") {return cmd_doc(1)}
  if !len(cmd) || same(cmd,"help") || same(cmd,"--help") || same(cmd,"-h") {return help()}
  if same(cmd,"--version") || same(cmd,"-V") {line(1,cat("rush ",rush_version()));return 0}
  if begins(cmd,"-") || ends(cmd,".r") {return forward(0)}
  if same(cmd,"bench") || same(cmd,"hub") || same(cmd,"up") || same(cmd,"dev") || same(cmd,"dashboard") {return forward_airbug(cmd)}
  if same(cmd,"test") && wants_airbug_test() {return forward_airbug("run")}
  if same(cmd,"pkg") {return forward_rush_pkg(1)}
  if is_rush_pkg_cmd(cmd) {return forward_rush_pkg(0)}
  if !len(io_env("RUSH_LEGACY_PKG")) && len(find_rush_pkg_bin()) && is_project_pkg_cmd(cmd) {
    return forward_rush_pkg(0)
  }
  mut opt=parse_args(cmd)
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
    mut rep=opt.repo
    if !checkout(rep,"",opt.offline,1) {return fail(rep.problem)}
    line(2,join("Resolved ",rep.ref,cat(" ",rep.rev)))
    return project(cmd,opt,rep.folder,1)
  }
  let root=find_project()
  if !len(root) {
    if same(cmd,"version") && io_argc()==1 {line(1,cat("rush ",rush_version()));return 0}
    return fail("no Rush.toml found, run rush init")
  }
  return project(cmd,opt,root,0)
}
cli()
