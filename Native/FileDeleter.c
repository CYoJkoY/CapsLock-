#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <wchar.h>

typedef LONG (NTAPI *SetInformation)(HANDLE, void *, const void *, ULONG, int);
typedef struct {
    wchar_t **files;
    SIZE_T count;
    SIZE_T capacity;
    volatile LONG next;
    volatile LONG failed;
    SetInformation setInformation;
} Work;
typedef struct Directory {
    struct Directory *next;
    HANDLE handle;
    wchar_t path[1];
} Directory;

static wchar_t *copyPath(const wchar_t *parent, const wchar_t *name) {
    SIZE_T length = wcslen(parent) + (name ? wcslen(name) + 1 : 0) + 1;
    wchar_t *path = HeapAlloc(GetProcessHeap(), 0, length * sizeof(wchar_t));
    if (!path) return NULL;
    wcscpy(path, parent);
    if (name) {
        wcscat(path, L"\\");
        wcscat(path, name);
    }
    return path;
}

static BOOL enqueue(Work *work, const wchar_t *path) {
    wchar_t *copy;
    if (work->count == work->capacity) {
        SIZE_T capacity = work->capacity ? work->capacity * 2 : 256;
        void *files = work->files
            ? HeapReAlloc(GetProcessHeap(), 0, work->files, capacity * sizeof(wchar_t *))
            : HeapAlloc(GetProcessHeap(), 0, capacity * sizeof(wchar_t *));
        if (!files) return FALSE;
        work->files = files;
        work->capacity = capacity;
    }
    copy = copyPath(path, NULL);
    if (!copy) return FALSE;
    work->files[work->count++] = copy;
    return TRUE;
}

static BOOL missing(void) {
    DWORD error = GetLastError();
    return error == ERROR_FILE_NOT_FOUND || error == ERROR_PATH_NOT_FOUND;
}

static BOOL unlinkPath(Work *work, const wchar_t *path) {
    ULONG_PTR ioStatus[2] = {0, 0};
    DWORD flags = 0x13;
    LONG status;
    HANDLE handle = CreateFileW(path, DELETE, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
        NULL, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, NULL);
    if (handle == INVALID_HANDLE_VALUE) return missing();
    status = work->setInformation(handle, ioStatus, &flags, sizeof(flags), 64);
    CloseHandle(handle);
    return status == 0;
}

static BOOL collect(Work *work, Directory **directories, const wchar_t *path, unsigned depth, DWORD attributes) {
    HANDLE handle;
    FILE_ATTRIBUTE_TAG_INFO tag;
    Directory *directory;
    WIN32_FIND_DATAW data;
    wchar_t *pattern;
    HANDLE listing;
    BOOL success = TRUE;
    DWORD error;
    if (attributes == INVALID_FILE_ATTRIBUTES) return missing();
    if (!(attributes & FILE_ATTRIBUTE_DIRECTORY) || (attributes & FILE_ATTRIBUTE_REPARSE_POINT))
        return enqueue(work, path);
    if (depth > 256) return FALSE;
    handle = CreateFileW(path, FILE_LIST_DIRECTORY | FILE_READ_ATTRIBUTES, FILE_SHARE_READ,
        NULL, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, NULL);
    if (handle == INVALID_HANDLE_VALUE) return FALSE;
    if (!GetFileInformationByHandleEx(handle, FileAttributeTagInfo, &tag, sizeof(tag))) {
        CloseHandle(handle);
        return FALSE;
    }
    if (tag.FileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) {
        CloseHandle(handle);
        return enqueue(work, path);
    }
    directory = HeapAlloc(GetProcessHeap(), 0, sizeof(Directory) + wcslen(path) * sizeof(wchar_t));
    if (!directory) {
        CloseHandle(handle);
        return FALSE;
    }
    wcscpy(directory->path, path);
    directory->handle = handle;
    directory->next = *directories;
    *directories = directory;
    pattern = copyPath(path, L"*");
    if (!pattern) return FALSE;
    listing = FindFirstFileW(pattern, &data);
    HeapFree(GetProcessHeap(), 0, pattern);
    if (listing == INVALID_HANDLE_VALUE) return missing();
    do {
        wchar_t *child;
        if (!wcscmp(data.cFileName, L".") || !wcscmp(data.cFileName, L"..")) continue;
        child = copyPath(path, data.cFileName);
        if (!child) { success = FALSE; break; }
        if (!collect(work, directories, child, depth + 1, data.dwFileAttributes)) success = FALSE;
        HeapFree(GetProcessHeap(), 0, child);
    } while (FindNextFileW(listing, &data));
    error = GetLastError();
    FindClose(listing);
    return success && error == ERROR_NO_MORE_FILES;
}

static DWORD WINAPI worker(void *parameter) {
    Work *work = parameter;
    for (;;) {
        LONG index = InterlockedIncrement(&work->next) - 1;
        if ((SIZE_T)index >= work->count) return 0;
        if (!unlinkPath(work, work->files[index])) InterlockedExchange(&work->failed, 1);
    }
}

__declspec(dllexport) int __cdecl CapsDeleteBatch(const wchar_t *const *paths, unsigned count) {
    Work work = {0};
    Directory *directories = NULL;
    HANDLE threads[3];
    unsigned threadCount = 0;
    unsigned index;
    BOOL success = TRUE;
    work.setInformation = (SetInformation)GetProcAddress(GetModuleHandleW(L"ntdll.dll"), "NtSetInformationFile");
    if (!work.setInformation || !paths || !count) return 0;
    for (index = 0; index < count; ++index)
        if (!collect(&work, &directories, paths[index], 0, GetFileAttributesW(paths[index]))) success = FALSE;
    if (work.count >= 64) {
        for (index = 0; index < 3; ++index) {
            HANDLE thread = CreateThread(NULL, 0, worker, &work, 0, NULL);
            if (thread) threads[threadCount++] = thread;
        }
    }
    worker(&work);
    for (index = 0; index < threadCount; ++index) {
        WaitForSingleObject(threads[index], INFINITE);
        CloseHandle(threads[index]);
    }
    while (directories) {
        Directory *directory = directories;
        directories = directory->next;
        CloseHandle(directory->handle);
        if (!unlinkPath(&work, directory->path)) success = FALSE;
        HeapFree(GetProcessHeap(), 0, directory);
    }
    for (index = 0; index < work.count; ++index)
        HeapFree(GetProcessHeap(), 0, work.files[index]);
    if (work.files) HeapFree(GetProcessHeap(), 0, work.files);
    return success && !work.failed;
}
