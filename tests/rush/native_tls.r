let cert=io_arg(0)
let key=io_arg(1)
let host=io_arg(2)
let mode=io_arg(3)
mut ca=u8_buf(4096)
mut k=u8_buf(4096)
let cf=io_open(cert,0)
let kf=io_open(key,0)
let cn=io_read(cf,ca,0,len(ca))
let kn=io_read(kf,k,0,len(k))
io_close(cf)
io_close(kf)
assert(cn>0 && kn>0)
let s=if mode=="file" {io_tls_make(0,cert,key)} else {io_tls_make_mem(0,ca,cn,k,kn)}
let c=if mode=="untrusted" {io_tls_make(1,io_arg(4),"")} else if mode=="file" {io_tls_make(1,cert,"")} else {io_tls_make_mem(1,ca,cn,u8_buf(0),0)}
assert(s>0 && c>0)
if mode!="file" && mode!="untrusted" {
    assert(io_tls_set_client_ca(s,ca,cn,mode!="optional")==0)
    if mode!="nocert" && mode!="optional" {assert(io_tls_set_identity(c,ca,cn,k,kn)==0)}
}
assert(io_tls_alpn(s,"h2")==0)
let listener=io_listen("127.0.0.1",0,4)
let client=io_dial("127.0.0.1",io_socket(listener,1))
mut p=u8_buf(8)
u8_put_le(p,0,4,listener)
p[4]=1
assert(io_poll(p,1,2000)==1)
let server=io_accept(listener)
assert(server>=0 && client>=0)
if mode=="memory" {
    mut bundle=u8_buf(4096)
    let fd=io_open(io_arg(4),0)
    let size=io_read(fd,bundle,0,len(bundle))
    io_close(fd)
    assert(size>cn && io_tls_make_mem(1,bundle,size,k,0)== -22)
    let invalid=io_tls_make_mem(0,ca,cn,k,kn)
    assert(invalid>0 && io_tls_set_client_ca(invalid,bundle,size,1)== -22)
    assert(io_tls_start(invalid,server,"")== -22 && io_tls_free(invalid)==0)
}
let ss=io_tls_start(s,server,"")
let cs=io_tls_start(c,client,host)
assert(ss>0 && cs>0)
assert(io_tls_set_client_ca(s,ca,cn,0)== -22)
assert(io_tls_set_identity(c,ca,cn,k,kn)== -22)
assert(io_tls_alpn(cs,"h2")==0)
assert(io_tls_free(s)==0 && io_tls_free(c)==0)
mut buf=u8_buf(1024)
mut cd=0
mut sd=0
for i in irange(0,4000) {
    if cd==0 {
        let x=io_tls_step(cs,0,buf,0,0)
        if x==1 {cd=1} else if x!= -35 && x!= -36 {cd=x;break}
    }
    if sd==0 {
        let y=io_tls_step(ss,0,buf,0,0)
        if y==1 {sd=1} else if y!= -35 && y!= -36 {sd=y;break}
    }
    if cd==1 && sd==1 {break}
}
if mode=="nocert" {
    assert(sd== -71 && io_tls_step(ss,0,buf,0,0)== -71)
} else if host=="incorrect.test" || mode=="untrusted" {
    assert(cd== -71 && io_tls_step(cs,4,buf,0,0)== -71)
} else {
    assert(cd==1 && sd==1)
    assert(io_tls_proto(cs)=="h2" && io_tls_proto(ss)=="h2")
    assert(len(io_tls_info(cs,0))>0 && len(io_tls_info(cs,1))>0)
    assert(io_tls_peer_cert(cs,buf,8)== -106)
    assert(io_tls_peer_cert(cs,buf,len(buf))>100 && buf[0]==48)
    if mode=="optional" {assert(io_tls_peer_cert(ss,buf,len(buf))==0)}
    if mode=="memory" {assert(io_tls_peer_cert(ss,buf,len(buf))>100 && buf[0]==48)}
    assert(io_tls_net(ss,1,buf,0,10,5)== -60)
    u8_write_str(buf,10,"hello")
    assert(io_tls_net(cs,2,buf,10,5,2000)==5)
    assert(io_tls_net(ss,1,buf,4,20,2000)==5)
    assert(u8_eq(buf,4,5,"hello"))
    assert(io_tls_step(ss,3,buf,0,0)==0)
    assert(io_tls_net(ss,4,buf,0,0,2000)>=0)
    assert(io_tls_net(cs,1,buf,0,10,2000)==0)
}
assert(io_tls_free(ss)==0 && io_tls_free(cs)==0)
assert(io_tls_free(ss)== -22 && io_tls_free(cs)== -22)
io_close(client)
io_close(server)
io_close(listener)
42
