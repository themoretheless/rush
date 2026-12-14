fn check_metal() -> int {
  let d=io_mtl_open()
  if d<=0 {return 77}
  if len(io_mtl_name(d))<3 || io_mtl_info(d,0)!=1 || io_mtl_info(d,1)<4096 || io_mtl_info(d,2)<4096 {return 1}
  let input=io_mtl_buffer(d,4116)
  let out=io_mtl_buffer(d,4116)
  if input<=0 || out<=0 || input==out {return 2}
  let buf=u8_buf(4120)
  for i in irange(0,1029) {u8_put_le(buf,1+i*4,4,i)}
  if io_mtl_upload(input,0,buf,1,4116)!=4116 {return 3}
  let source="kernel void add(device const unsigned int *s [[buffer(0)]], device unsigned int *v [[buffer(1)]], unsigned int i [[thread_position_in_grid]]) { v[i]=s[i]*3+17; }"
  let pipeline=io_mtl_compile(d,source,"add")
  if pipeline<=0 {
    let s=io_mtl_error()
    let b=u8_buf(len(s))
    u8_write_str(b,0,s)
    io_write(2,b,0,len(s))
    return 4
  }
  let a=i64_buf(2)
  a[0]=input;a[1]=out
  if io_mtl_run(pipeline,a,1029,1,1,64)!=0 {return 5}
  if io_mtl_read(out,0,buf,2,4116)!=4116 {return 6}
  for i in irange(0,1029) {if u8_le(buf,2+i*4,4)!=i*3+17 {return 7}}
  if io_mtl_info(pipeline,3)<1 || io_mtl_info(out,4)!=d || io_mtl_info(input,1)!=4116 {return 9}
  if io_mtl_upload(input,1,buf,0,4116)!= -22 || io_mtl_read(input,0,buf,5,4116)!= -22 || io_mtl_read(input,0,buf,-1,0)!= -22 {return 10}
  if io_mtl_run(pipeline,a,0,1,1,1)!= -22 || io_mtl_run(pipeline,a,1,1,1,io_mtl_info(pipeline,1)+1)!= -22 {return 11}
  let few=i64_buf(1)
  few[0]=input
  if io_mtl_run(pipeline,few,1,1,1,1)!= -22 {return 12}
  let other=io_mtl_open()
  a[1]=io_mtl_buffer(other,4116)
  if io_mtl_run(pipeline,a,1,1,1,1)!= -22 || io_mtl_close(other) {return 13}
  if io_mtl_info(a[1],1)!= -22 || io_mtl_compile(d,"invalid kernel","add")>=0 || !len(io_mtl_error()) {return 14}
  if io_mtl_compile(d,source,"unknown")>=0 || io_mtl_close(pipeline)!=0 || io_mtl_close(pipeline)!= -22 {return 15}
  if io_mtl_close(d)!=0 || io_mtl_close(out)!= -22 {return 8}
  return 1337
}
check_metal()
