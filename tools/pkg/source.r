// A package imports its direct dependencies explicitly. Version 0.1 has
// a single global namespace. Fail on collisions before compiling the unit.
struct Unit {file:str,raw:Bytes,t:i64_buf,n:int,start:int}
readonly struct Symbol {name:str,where:str}
struct Bundle {units:Unit[],header:Bytes,code:Bytes,defs:Symbol[],problem:str}
fn unit(file:str,mut raw:Bytes) -> Unit {
  mut u=Unit{file:file,raw:raw,t:i64_buf(0),n:0,start:0}
  if !u.raw.bad && u.raw.n>0 {
    u.t=i64_buf(u.raw.n/3+32)
    u.n=io_tokens(u.raw.data,u.raw.n,u.t)
    if u.n>len(u.t) {
      u.t=i64_buf(u.n)
      if io_tokens(u.raw.data,u.raw.n,u.t)!=u.n || u.n>len(u.t) {u.n= -1}
    }
  }
  return u
}
fn token(u:Unit,i:int) -> int {
  if i<0 || i>=u.n {return 0}
  return u.t[i]&127
}
fn start_of(u:Unit,i:int) -> int {
  if i<0 || i>=u.n {return u.raw.n}
  return u.t[i]>>32
}
fn literal(u:Unit,i:int) -> str {
  return io_string(u.raw.data,start_of(u,i),u.t[i]>>8&16777215)
}
fn location(u:Unit,offset:int) -> str {
  mut row=1
  mut col=1
  for i in irange(0,offset) {
    let ch=u.raw.data[i]
    if ch==10 {row+=1;col=1}
    else if (ch&192)!=128 {col+=1}
  }
  return join(u.file,":",join(number(row),":",number(col)))
}
fn issue(mut b:Bundle,u:Unit,i:int,msg:str) -> int {
  b.problem=join(location(u,start_of(u,i)),": ",msg)
  return 0
}
fn define(mut b:Bundle,u:Unit,i:int) -> int {
  if token(u,i)!=3 {return issue(b,u,i,"expected a declaration name")}
  let name=literal(u,i)
  mut slot=u8_hash(u.raw.data,start_of(u,i),len(name))&32767
  for j in irange(0,len(b.defs)) {
    let sym=b.defs[slot]
    if !len(sym.name) {
      b.defs[slot]=Symbol{name:name,where:u.file}
      return 1
    }
    if same(sym.name,name) {return issue(b,u,i,join(name," already declared in ",sym.where))}
    slot=(slot+1)&32767
  }
  return issue(b,u,i,"too many declarations")
}
fn declarations(mut b:Bundle,u:Unit,start:int,lib:int) -> int {
  mut i=start
  mut depth=0
  while i<u.n-1 {
    let k=token(u,i)
    if !depth && (k==10 || k==26) {
      if !define(b,u,i+1) {return 0}
      if lib {
        i+=2
        if k==10 {
          if token(u,i)!=30 {return issue(b,u,i,"expected function parameters")}
          while i<u.n && token(u,i)!=31 {
            if token(u,i)==32 || token(u,i)==33 {return issue(b,u,i,"invalid parameters")}
            i+=1
          }
          i+=1
          if token(u,i)==61 {
            if token(u,i+1)!=3 {return issue(b,u,i,"expected result type")}
            i+=2
            if token(u,i)==34 && token(u,i+1)==35 {i+=2}
          }
        }
        if token(u,i)!=32 {return issue(b,u,i,"expected declaration body")}
        depth=1
      }
    } else if !depth && lib {
      if k!=37 && !(k==11 && token(u,i+1)==10) {
        return issue(b,u,i,"libraries can only contain functions and structs")
      }
    } else if k==32 {depth+=1}
    else if k==33 {
      if !depth {return issue(b,u,i,"unexpected closing brace")}
      depth-=1
    }
    i+=1
  }
  if depth {return issue(b,u,i,"unclosed declaration")}
  return 1
}
// Aliased Git packages get a prefix on their own declarations and references.
// Token ranges keep strings, comments, member names and substrings intact.
fn qualified(mut b:Bundle,mut u:Unit,p:Package,imports:i64_buf,start:int) -> int {
  let alias=len(p.repo.actual)>0
  mut exported=i64_buf(if alias {32768} else {0})
  mut depth=0
  if alias {
    mut count=0
    for i in irange(start,u.n-1) {
      let k=token(u,i)
      if !depth && (k==10 || k==26) && token(u,i+1)==3 {
        let name=literal(u,i+1)
        mut slot=u8_hash(u.raw.data,start_of(u,i+1),len(name))&32767
        if count>=16384 {return issue(b,u,i,"too many exports")}
        while exported[slot] {slot=(slot+1)&32767}
        exported[slot]=i+1
        count+=1
      }
      if k==32 {depth+=1}
      if k==33 {depth-=1}
    }
  }
  mut out=bytes(u.raw.n+64)
  mut last=0
  for i in irange(start,u.n-1) {
    if token(u,i)==3 && token(u,i-1)!=62 {
      let first=start_of(u,i)
      let size=u.t[i]>>8&16777215
      mut qualified=0
      if token(u,i+1)==62 && token(u,i+2)==3 {
        let index=lookup(p,literal(u,i))
        if index>=0 && imports[index] {
          if start_of(u,i+1)!=first+size || start_of(u,i+2)!=first+size+1 {
            return issue(b,u,i,"write alias.member without whitespace")
          }
          if len(p.deps[index].repo.actual) {u.raw.data[first+size]=95}
          else {for pos in irange(first,first+size+1) {u.raw.data[pos]=32}}
          qualified=1
        }
      }
      if alias && !qualified && token(u,i+1)!=38 {
        mut slot=u8_hash(u.raw.data,first,size)&32767
        while exported[slot] {
          if u8_eq(u.raw.data,first,size,literal(u,exported[slot])) {
            span(out,u.raw,last,first)
            add(out,p.name);byte(out,95)
            last=first
            break
          }
          slot=(slot+1)&32767
        }
      }
    }
  }
  if out.n {
    span(out,u.raw,last,u.raw.n)
    mut changed=unit(u.file,out)
    if changed.n<=0 {return issue(b,u,start,"could not qualify package exports")}
    u.raw=changed.raw;u.n=changed.n;u.t=changed.t
  }
  return 1
}
fn include(mut g:Graph,mut b:Bundle,p:Package,mut u:Unit,lib:int) -> int {
  if u.raw.bad {return issue(b,u,0,"cannot read source")}
  if u.n<=0 {return issue(b,u,0,"empty source or invalid token")}
  mut imports=i64_buf(p.n)
  mut aliases=0
  mut i=0
  while token(u,i)==37 {i+=1}
  while token(u,i)==3 && same(literal(u,i),"use") && token(u,i+1)==3 {
    if u.t[i+1]&128 {return issue(b,u,i,"expected module after use")}
    let name=literal(u,i+1)
    if std_name(name) {add(b.header,"use ");add(b.header,name);byte(b.header,10)}
    else {
      if lookup(p,name)<0 {return issue(b,u,i,cat("undeclared dependency ",name))}
      let index=lookup(p,name)
      imports[index]=1
      aliases=1
      let j=node(g,name)
      if j<0 {return issue(b,u,i,cat("missing dependency ",name))}
      mut imported=g.items[j]
      imported.visit=1
    }
    i+=2
    if token(u,i)!=0 && token(u,i)!=37 && !(u.t[i]&128) {
      return issue(b,u,i,"use must end with a newline or semicolon")
    }
    while token(u,i)==37 {i+=1}
  }
  if (aliases || len(p.repo.actual)) && !qualified(b,u,p,imports,i) {return 0}
  // Preserve byte offsets and newlines for source diagnostics.
  if i>0 {
    let last=i-1
    let end=start_of(u,last)+(u.t[last]>>8&16777215)
    for j in irange(0,end) {if u.raw.data[j]!=10 {u.raw.data[j]=32}}
  }
  return declarations(b,u,i,lib)
}
fn bundle(mut g:Graph,test:int) -> Bundle {
  mut empty=unit("",bytes(0))
  let blank=Symbol{name:"",where:""}
  mut b=Bundle{units:array(g.count+1,empty),header:bytes(64),code:bytes(4096),defs:array(32768,blank),problem:""}
  for j in irange(0,g.n) {mut dep=g.items[j];dep.visit=0}
  let root=g.items[0]
  if test {
    let test_path=path(root.dir,"tests/test.r")
    mut t=unit(test_path,read_file(test_path))
    if !include(g,b,root,t,0) {return b}
    b.units[g.count]=t
  }
  if !test || same(root.kind,"lib") {
    mut rmut=g.items[0]
    rmut.visit=1
  }
  mut j=g.count
  while j>0 {
    j-=1
    mut p=g.order[j]
    if p.visit {
      let lib=same(p.kind,"lib")
      let name=if lib {"src/lib.r"} else {"src/main.r"}
      let file=path(p.dir,name)
      if j==g.count-1 {
        if !dir_exists_for_source(p.dir) {b.problem=cat("invalid src directory in ",p.dir);return b}
        p.source=read_file(file)
      }
      // Keep the hashed original untouched for publication.
      mut copy=bytes(p.source.n)
      span(copy,p.source,0,p.source.n)
      mut u=unit(file,copy)
      if !include(g,b,p,u,lib) {return b}
      b.units[j]=u
    }
  }
  span(b.code,b.header,0,b.header.n)
  for k in irange(0,len(b.units)) {
    mut file=b.units[k]
    if file.n>0 {
      file.start=b.code.n
      span(b.code,file.raw,0,file.raw.n)
      byte(b.code,10)
    }
  }
  if b.code.bad {b.problem="combined sources exceed the size limit"}
  return b
}
fn diagnostic(b:Bundle,text:Bytes) -> int {
  let key="source byte "
  let at=u8_find(text.data,0,text.n,key)
  if at>=0 {
    mut i=at+len(key)
    mut pos=0
    while i<text.n && digit(text.data[i]) {pos=pos*10+text.data[i]-48;i+=1}
    mut k=len(b.units)
    while k>0 {
      k-=1
      let u=b.units[k]
      if u.n>0 && pos>=u.start {
        let offset=if pos>u.start+u.raw.n {u.raw.n} else {pos-u.start}
        return line(2,cat(location(u,offset),": compilation failed"))
      }
    }
  }
  return 0
}
