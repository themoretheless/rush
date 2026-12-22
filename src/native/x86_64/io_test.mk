.PHONY: test-io
test: test-io
test-io: $(BUILD)/rush
	@test "$$($(BUILD)/rush --io -e 'io_argc()*10+len(io_arg(1))+len(io_arg(2))' -- --status ёж)" = 24
	@test "$$(RUSH_TEST_IO=hello $(BUILD)/rush --io -e 'len(io_env("RUSH_TEST_IO"))')" = 5
	@set -eu; dir=$$(mktemp -d); trap 'rm -f "$$dir/data" "$$dir/check.r"; rmdir "$$dir"' EXIT; \
	printf '%s\n' 'let fd=io_open(io_arg(0),2); mut b=u8_buf(8200); b[8191]=42' \
	'let w=io_write(fd,b,0,8192); b[8191]=0; let r=io_pread(fd,b,0,8192,0)' \
	'let s=io_seek(fd,8191,0); let t=io_read(fd,b,1,1); let c=io_close(fd)' \
	'len(io_source())>0 && w==8192 && r==8192 && b[8191]==42 && s==8191 && t==1 && b[1]==42 && c==0' >"$$dir/check.r"; \
	test "$$($(BUILD)/rush --io "$$dir/check.r" -- "$$dir/data")" = 1
	@set -eu; dir=$$(mktemp -d); trap 'if test -f "$$dir/data"; then unlink "$$dir/data"; fi; rmdir "$$dir"' EXIT; \
	src=$$(printf '%s\n' 'let fd=io_open(io_arg(0),2); mut v=u8_buf(13)' \
	'u8_write_str(v,0,"/bin/echo"); u8_write_str(v,10,"ok"); let s=io_run(v,13,fd,-1)' \
	'let r=io_pread(fd,v,1,8,0); mut b=u8_buf(6)' \
	'let short=s==0 && r==3 && v[4]==47 && u8_eq(v,1,2,"ok") && io_stat(io_arg(0),0)==3' \
	'let dir=io_listdir(io_arg(1),b)==6 && b[0]==8 && u8_eq(b,1,4,"data") && b[5]==0' \
	'mut large=u8_buf(16386); large[16385]=42; let w=io_write(fd,large,1,16385)' \
	'let n=io_pread(fd,large,0,16385,3); let c=io_close(fd)' \
	'short && dir && io_listdir(io_arg(1),u8_buf(5))==-34 && w==16385 && n==w && large[16384]==42 && c==0'); \
	test "$$($(BUILD)/rush --io -e "$$src" -- "$$dir/data" "$$dir")" = 1
# A failed start must not keep descriptors: the 65th would report -24. The
# missing program is -20, or -2 from posix_spawnp of macOS 15.
	@ulimit -n 64 && test "$$($(BUILD)/rush --io -e 'mut v=u8_buf(13);u8_write_str(v,0,"/dev/null/no");mut n=0;for i in irange(0,128) {let r=io_spawn(v,13,1);if r==-20 || r==-2 {n+=1}};n')" = 128
