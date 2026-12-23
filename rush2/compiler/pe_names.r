// Functions of Windows by the library that exports them, for the import table of pe.r. A program can be made on any system, so nothing is
// asked for on the disk. A name that is missing here is reported like one that nobody defines.

fn PE_LIBS() -> int { return 7 }

fn pe_lib_name(mut b: Bytes, lib: int) {
    if lib == 0 { put_str(b, "KERNEL32.dll") }
    if lib == 1 { put_str(b, "api-ms-win-core-synch-l1-2-0.dll") }
    if lib == 2 { put_str(b, "bcryptprimitives.dll") }
    if lib == 3 { put_str(b, "ntdll.dll") }
    if lib == 4 { put_str(b, "ADVAPI32.dll") }
    if lib == 5 { put_str(b, "SHELL32.dll") }
    if lib == 6 { put_str(b, "WS2_32.dll") }
}

// The names of a library, a blank behind each
fn pe_names(mut b: Bytes, lib: int) {
    if lib == 0 {
        put_str(b, "AcquireSRWLockExclusive AcquireSRWLockShared AddVectoredContinueHandler AddVectoredExceptionHandler AllocConsole ")
        put_str(b, "AssignProcessToJobObject AttachConsole CancelIo CancelIoEx CancelSynchronousIo CancelThreadpoolIo CloseHandle ")
        put_str(b, "CloseThreadpool CloseThreadpoolIo CloseThreadpoolTimer CloseThreadpoolWork CompareFileTime CompareStringOrdinal ")
        put_str(b, "ConnectNamedPipe ConvertFiberToThread ConvertThreadToFiberEx CopyFileExW CopyFileW CreateDirectoryW CreateEventExW ")
        put_str(b, "CreateEventW CreateFiberEx CreateFile2 CreateFileMappingW CreateFileW CreateHardLinkW CreateIoCompletionPort ")
        put_str(b, "CreateJobObjectW CreateMutexW CreateNamedPipeW CreatePipe CreateProcessW CreateSemaphoreW CreateSymbolicLinkW ")
        put_str(b, "CreateThread CreateThreadpool CreateThreadpoolIo CreateThreadpoolTimer CreateThreadpoolWork CreateToolhelp32Snapshot ")
        put_str(b, "CreateWaitableTimerExW CreateWaitableTimerW DeleteCriticalSection DeleteFiber DeleteFileW ")
        put_str(b, "DeleteProcThreadAttributeList DeviceIoControl DisconnectNamedPipe DuplicateHandle EnterCriticalSection ExitProcess ")
        put_str(b, "ExitThread ExpandEnvironmentStringsW FileTimeToLocalFileTime FileTimeToSystemTime FillConsoleOutputCharacterW ")
        put_str(b, "FindClose FindFirstFileExW FindFirstFileW FindNextFileW FlsAlloc FlsFree FlsGetValue FlsSetValue ")
        put_str(b, "FlushConsoleInputBuffer FlushFileBuffers FlushInstructionCache FlushProcessWriteBuffers FlushViewOfFile FormatMessageW ")
        put_str(b, "FreeConsole FreeEnvironmentStringsW FreeLibrary GenerateConsoleCtrlEvent GetACP GetActiveProcessorCount ")
        put_str(b, "GetActiveProcessorGroupCount GetCommandLineA GetCommandLineW GetComputerNameExW GetComputerNameW GetConsoleCP ")
        put_str(b, "GetConsoleMode GetConsoleOutputCP GetConsoleScreenBufferInfo GetConsoleWindow GetCurrentDirectoryW GetCurrentProcess ")
        put_str(b, "GetCurrentProcessId GetCurrentProcessorNumber GetCurrentProcessorNumberEx GetCurrentThread GetCurrentThreadId ")
        put_str(b, "GetCurrentThreadStackLimits GetDiskFreeSpaceExW GetDriveTypeW GetDynamicTimeZoneInformation GetEnvironmentStringsW ")
        put_str(b, "GetEnvironmentVariableW GetErrorMode GetExitCodeProcess GetExitCodeThread GetFileAttributesExW GetFileAttributesW ")
        put_str(b, "GetFileInformationByHandle GetFileInformationByHandleEx GetFileSize GetFileSizeEx GetFileTime GetFileType ")
        put_str(b, "GetFinalPathNameByHandleW GetFullPathNameW GetHandleInformation GetLargePageMinimum GetLastError GetLocalTime ")
        put_str(b, "GetLogicalDrives GetLogicalProcessorInformation GetLogicalProcessorInformationEx GetLongPathNameW GetModuleFileNameW ")
        put_str(b, "GetModuleHandleA GetModuleHandleExW GetModuleHandleW GetNativeSystemInfo GetNumberOfConsoleInputEvents ")
        put_str(b, "GetOverlappedResult GetOverlappedResultEx GetPriorityClass GetProcAddress GetProcessAffinityMask ")
        put_str(b, "GetProcessGroupAffinity GetProcessHeap GetProcessId GetProcessIdOfThread GetProcessTimes GetProductInfo ")
        put_str(b, "GetQueuedCompletionStatus GetQueuedCompletionStatusEx GetShortPathNameW GetStartupInfoW GetStdHandle ")
        put_str(b, "GetSystemDirectoryW GetSystemInfo GetSystemTime GetSystemTimeAdjustment GetSystemTimeAsFileTime ")
        put_str(b, "GetSystemTimePreciseAsFileTime GetSystemTimes GetTempFileNameW GetTempPathW GetThreadContext GetThreadGroupAffinity ")
        put_str(b, "GetThreadId GetThreadPriority GetThreadTimes GetTickCount GetTickCount64 GetTimeZoneInformation ")
        put_str(b, "GetTimeZoneInformationForYear GetUserDefaultLocaleName GetVersionExW GetVolumeInformationW GetWindowsDirectoryW ")
        put_str(b, "GlobalMemoryStatusEx HeapAlloc HeapCreate HeapDestroy HeapFree HeapReAlloc HeapSize InitOnceExecuteOnce ")
        put_str(b, "InitializeConditionVariable InitializeCriticalSection InitializeCriticalSectionAndSpinCount ")
        put_str(b, "InitializeProcThreadAttributeList InitializeSListHead InitializeSRWLock IsDebuggerPresent IsProcessInJob ")
        put_str(b, "IsProcessorFeaturePresent IsWow64Process2 K32GetPerformanceInfo K32GetProcessMemoryInfo LeaveCriticalSection ")
        put_str(b, "LoadLibraryExW LoadLibraryW LocalAlloc LocalFileTimeToFileTime LocalFree LockFile LockFileEx MapViewOfFile ")
        put_str(b, "MapViewOfFileEx MoveFileExW MoveFileW MulDiv MultiByteToWideChar OpenFileMappingW OpenProcess OpenThread ")
        put_str(b, "OutputDebugStringA OutputDebugStringW PeekConsoleInputW PeekNamedPipe PostQueuedCompletionStatus PrefetchVirtualMemory ")
        put_str(b, "Process32FirstW Process32NextW QueryDosDeviceW QueryFullProcessImageNameW QueryInformationJobObject ")
        put_str(b, "QueryPerformanceCounter QueryPerformanceFrequency QueryProcessCycleTime QueryThreadCycleTime ")
        put_str(b, "QueryUnbiasedInterruptTime QueueUserAPC RaiseException RaiseFailFastException ReadConsoleInputW ReadConsoleW ")
        put_str(b, "ReadDirectoryChangesW ReadFile ReadFileEx ReadFileScatter ReadProcessMemory ReleaseMutex ReleaseSRWLockExclusive ")
        put_str(b, "ReleaseSRWLockShared ReleaseSemaphore RemoveDirectoryW RemoveVectoredContinueHandler RemoveVectoredExceptionHandler ")
        put_str(b, "ReplaceFileW ResetEvent ResumeThread RtlAddFunctionTable RtlCaptureContext RtlCaptureStackBackTrace ")
        put_str(b, "RtlDeleteFunctionTable RtlInstallFunctionTableCallback RtlLookupFunctionEntry RtlPcToFileHeader RtlRestoreContext ")
        put_str(b, "RtlUnwindEx RtlVirtualUnwind SearchPathW SetConsoleCP SetConsoleCtrlHandler SetConsoleCursorPosition SetConsoleMode ")
        put_str(b, "SetConsoleOutputCP SetConsoleTextAttribute SetConsoleTitleW SetCurrentDirectoryW SetDefaultDllDirectories SetEndOfFile ")
        put_str(b, "SetEnvironmentVariableW SetErrorMode SetEvent SetFileAttributesW SetFileCompletionNotificationModes ")
        put_str(b, "SetFileInformationByHandle SetFilePointer SetFilePointerEx SetFileTime SetFileValidData SetHandleInformation ")
        put_str(b, "SetInformationJobObject SetLastError SetNamedPipeHandleState SetPriorityClass SetProcessAffinityMask ")
        put_str(b, "SetProcessWorkingSetSize SetStdHandle SetSystemTime SetThreadAffinityMask SetThreadContext SetThreadDescription ")
        put_str(b, "SetThreadErrorMode SetThreadExecutionState SetThreadGroupAffinity SetThreadIdealProcessor SetThreadIdealProcessorEx ")
        put_str(b, "SetThreadPriority SetThreadPriorityBoost SetThreadStackGuarantee SetThreadpoolThreadMaximum SetThreadpoolThreadMinimum ")
        put_str(b, "SetThreadpoolTimer SetUnhandledExceptionFilter SetWaitableTimer SetWaitableTimerEx SignalObjectAndWait Sleep ")
        put_str(b, "SleepConditionVariableCS SleepConditionVariableSRW SleepEx StartThreadpoolIo SubmitThreadpoolWork SuspendThread ")
        put_str(b, "SwitchToFiber SwitchToThread SystemTimeToFileTime SystemTimeToTzSpecificLocalTime TerminateJobObject TerminateProcess ")
        put_str(b, "TerminateThread TlsAlloc TlsFree TlsGetValue TlsSetValue TransactNamedPipe TryAcquireSRWLockExclusive ")
        put_str(b, "TryAcquireSRWLockShared TryEnterCriticalSection TzSpecificLocalTimeToSystemTime UnhandledExceptionFilter UnlockFile ")
        put_str(b, "UnlockFileEx UnmapViewOfFile UpdateProcThreadAttribute VerSetConditionMask VerifyVersionInfoW VirtualAlloc ")
        put_str(b, "VirtualAllocEx VirtualAllocExNuma VirtualFree VirtualFreeEx VirtualLock VirtualProtect VirtualProtectEx VirtualQuery ")
        put_str(b, "VirtualQueryEx VirtualUnlock WaitForMultipleObjects WaitForMultipleObjectsEx WaitForSingleObject WaitForSingleObjectEx ")
        put_str(b, "WaitForThreadpoolIoCallbacks WaitForThreadpoolTimerCallbacks WaitForThreadpoolWorkCallbacks WaitNamedPipeW ")
        put_str(b, "WakeAllConditionVariable WakeConditionVariable WideCharToMultiByte WriteConsoleA WriteConsoleW WriteFile WriteFileEx ")
        put_str(b, "WriteFileGather WriteProcessMemory ")
    }
    if lib == 1 {
        put_str(b, "WaitOnAddress WakeByAddressAll WakeByAddressSingle ")
    }
    if lib == 2 {
        put_str(b, "ProcessPrng ")
    }
    if lib == 3 {
        put_str(b, "NtCancelWaitCompletionPacket NtClose NtCreateFile NtDelayExecution NtOpenFile NtQueryDirectoryFile ")
        put_str(b, "NtQueryInformationFile NtQueryInformationProcess NtQueryInformationThread NtQuerySystemInformation ")
        put_str(b, "NtQueryTimerResolution NtReadFile NtSetInformationFile NtSetInformationProcess NtSetInformationThread ")
        put_str(b, "NtSetTimerResolution NtWriteFile RtlDosPathNameToNtPathName_U_WithStatus RtlFreeUnicodeString RtlGetVersion RtlNtStatusToDosError ")
    }
    if lib == 4 {
        put_str(b, "AdjustTokenPrivileges DuplicateTokenEx FreeSid GetTokenInformation GetUserNameW LookupAccountSidW ")
        put_str(b, "LookupPrivilegeValueW OpenProcessToken OpenThreadToken RegCloseKey RegEnumKeyExW RegEnumValueW RegOpenKeyExW ")
        put_str(b, "RegQueryInfoKeyW RegQueryValueExW SystemFunction036 ")
    }
    if lib == 5 {
        put_str(b, "CommandLineToArgvW SHGetKnownFolderPath ")
    }
    if lib == 6 {
        put_str(b, "FreeAddrInfoExW FreeAddrInfoW GetAddrInfoExCancel GetAddrInfoExW GetAddrInfoW GetNameInfoW WSAAccept WSACleanup ")
        put_str(b, "WSACloseEvent WSAConnect WSACreateEvent WSADuplicateSocketW WSAEnumNetworkEvents WSAEventSelect WSAGetLastError ")
        put_str(b, "WSAGetOverlappedResult WSAIoctl WSAPoll WSARecv WSARecvFrom WSAResetEvent WSASend WSASendTo WSASetEvent ")
        put_str(b, "WSASetLastError WSASocketW WSAStartup WSAWaitForMultipleEvents accept bind closesocket connect gethostname getpeername ")
        put_str(b, "getsockname getsockopt htonl htons inet_ntop inet_pton ioctlsocket listen ntohl ntohs recv recvfrom select send sendto ")
        put_str(b, "setsockopt shutdown socket ")
    }
}
