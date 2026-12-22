// System functions most programs never call. Every imported name costs about
// 50 thousand instructions each time a process starts, so these are not
// imported: the names below lead to lazy_imports.S, which looks a function up
// when it is first called.
#ifndef RUSH_LAZY_IMPORTS
#define RUSH_LAZY_IMPORTS
// Sockets and readiness
#define _accept                                     _rush_lazy_accept
#define _bind                                       _rush_lazy_bind
#define _connect                                    _rush_lazy_connect
#define _freeaddrinfo                               _rush_lazy_freeaddrinfo
#define _getaddrinfo                                _rush_lazy_getaddrinfo
#define _getsockname                                _rush_lazy_getsockname
#define _getsockopt                                 _rush_lazy_getsockopt
#define _inet_pton                                  _rush_lazy_inet_pton
#define _kevent                                     _rush_lazy_kevent
#define _kqueue                                     _rush_lazy_kqueue
#define _listen                                     _rush_lazy_listen
#define _poll                                       _rush_lazy_poll
#define _setsockopt                                 _rush_lazy_setsockopt
#define _shutdown                                   _rush_lazy_shutdown
#define _socket                                     _rush_lazy_socket
#define _socketpair                                 _rush_lazy_socketpair
// Processes
#define _execv                                      _rush_lazy_execv
#define _kill                                       _rush_lazy_kill
#define _posix_spawn                                _rush_lazy_posix_spawn
#define _posix_spawn_file_actions_adddup2           _rush_lazy_posix_spawn_file_actions_adddup2
#define _posix_spawn_file_actions_addinherit_np     _rush_lazy_posix_spawn_file_actions_addinherit_np
#define _posix_spawn_file_actions_addopen           _rush_lazy_posix_spawn_file_actions_addopen
#define _posix_spawn_file_actions_destroy           _rush_lazy_posix_spawn_file_actions_destroy
#define _posix_spawn_file_actions_init              _rush_lazy_posix_spawn_file_actions_init
#define _posix_spawnattr_destroy                    _rush_lazy_posix_spawnattr_destroy
#define _posix_spawnattr_init                       _rush_lazy_posix_spawnattr_init
#define _posix_spawnattr_setflags                   _rush_lazy_posix_spawnattr_setflags
#define _posix_spawnp                               _rush_lazy_posix_spawnp
#define _setitimer                                  _rush_lazy_setitimer
#define _waitpid                                    _rush_lazy_waitpid
// Directories and files, past open, read, write and close
#define _closedir                                   _rush_lazy_closedir
#define _fdopendir                                  _rush_lazy_fdopendir
#define _fsync                                      _rush_lazy_fsync
#define _ftruncate                                  _rush_lazy_ftruncate
#define _lstat                                      _rush_lazy_lstat
#define _mkdir                                      _rush_lazy_mkdir
#define _mkdtemp                                    _rush_lazy_mkdtemp
#define _pread                                      _rush_lazy_pread
#define _readdir                                    _rush_lazy_readdir
#define _rename                                     _rush_lazy_rename
#define _rmdir                                      _rush_lazy_rmdir
#define _strtof                                     _rush_lazy_strtof
#define _unlink                                     _rush_lazy_unlink
// Digests
#define _CCHmac                                     _rush_lazy_CCHmac
#define _CC_SHA256                                  _rush_lazy_CC_SHA256
#endif
