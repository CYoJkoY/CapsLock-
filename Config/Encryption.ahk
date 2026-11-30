#Requires AutoHotkey v2.0

; Legacy-only single-byte XOR, kept so clipboard-history files written before
; the DPAPI format can still be read once. New writes never use it.
CryptBuffer( buf ) {
    key := AppState.ENCRYPT_KEY
    ptr := buf.Ptr
    size := buf.Size
    loop size // 4 {
        offset := ( A_Index - 1 ) * 4
        NumPut( "UInt", NumGet( ptr + offset, "UInt" ) ^ ( key * 0x01010101 ), ptr + offset )
    }

    remOffset := size - Mod( size, 4 )
    loop Mod( size, 4 ) {
        idx := remOffset + A_Index - 1
        NumPut( "UChar", NumGet( ptr + idx, "UChar" ) ^ key, ptr + idx )
    }
    return buf
}

class DPAPI {
    ; Blob layout: a DWORD payload length followed by the raw bytes, then the
    ; DATA_BLOB struct itself. CryptProtectData fills outputBlob with another
    ; (length, pointer) pair plus a LocalAlloc'd payload that the caller frees.
    static Protect(plainBuffer) {
        if !IsObject(plainBuffer)
            throw ValueError("DPAPI.Protect expects a Buffer object.")

        inputBlob := Buffer(8 + A_PtrSize, 0)
        outputBlob := Buffer(8 + A_PtrSize, 0)
        ptrOffset := A_PtrSize == 8 ? 8 : 4

        NumPut("UInt", plainBuffer.Size, inputBlob, 0)
        NumPut("Ptr", plainBuffer.Ptr, inputBlob, ptrOffset)

        ok := DllCall(
            "Crypt32\CryptProtectData",
            "Ptr", inputBlob.Ptr,
            "Ptr", 0,
            "Ptr", 0,
            "Ptr", 0,
            "Ptr", 0,
            "UInt", 0x1,
            "Ptr", outputBlob.Ptr,
            "Int"
        )

        if !ok
            throw OSError("CryptProtectData failed.")

        return this._TakeBlob(outputBlob)
    }

    static Unprotect(encryptedBuffer) {
        if !IsObject(encryptedBuffer)
            throw ValueError("DPAPI.Unprotect expects a Buffer object.")

        inputBlob := Buffer(8 + A_PtrSize, 0)
        outputBlob := Buffer(8 + A_PtrSize, 0)
        ptrOffset := A_PtrSize == 8 ? 8 : 4

        NumPut("UInt", encryptedBuffer.Size, inputBlob, 0)
        NumPut("Ptr", encryptedBuffer.Ptr, inputBlob, ptrOffset)

        ok := DllCall(
            "Crypt32\CryptUnprotectData",
            "Ptr", inputBlob.Ptr,
            "Ptr", 0,
            "Ptr", 0,
            "Ptr", 0,
            "Ptr", 0,
            "UInt", 0x1,
            "Ptr", outputBlob.Ptr,
            "Int"
        )

        if !ok
            throw OSError("CryptUnprotectData failed.")

        return this._TakeBlob(outputBlob)
    }

    static _TakeBlob(blob) {
        ptrOffset := A_PtrSize == 8 ? 8 : 4
        size := NumGet(blob, 0, "UInt")
        sourcePtr := NumGet(blob, ptrOffset, "Ptr")
        result := Buffer(size, 0)

        if size > 0
            DllCall("Kernel32\RtlMoveMemory", "Ptr", result.Ptr, "Ptr", sourcePtr, "Ptr", size)

        DllCall("Kernel32\LocalFree", "Ptr", sourcePtr)
        return result
    }
}
