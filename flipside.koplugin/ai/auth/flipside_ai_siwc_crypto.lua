-- Local cryptographic primitives for the documented Sign in with ChatGPT flow.
-- Fail closed if this KOReader build does not expose OpenSSL's RSA/SHA256 API.
local M={}
local function library()
    local ffi=require('ffi')
    for _,decl in ipairs({
        'unsigned char *SHA256(const unsigned char *d, size_t n, unsigned char *md);',
        'void *RSA_new(void);', 'void RSA_free(void *r);',
        'void *BN_bin2bn(const unsigned char *s, int len, void *ret);', 'void BN_free(void *a);',
        'int RSA_set0_key(void *r, void *n, void *e, void *d);',
        'int RSA_verify(int type, const unsigned char *m, unsigned int m_len, const unsigned char *sigbuf, unsigned int siglen, void *rsa);',
    }) do pcall(ffi.cdef,decl) end
    for _,name in ipairs({'crypto','libcrypto.so.3','libcrypto.so.1.1','libs/libcrypto.so','libcrypto.so'}) do
        local ok,lib=pcall(ffi.load,name)
        if ok then
            local available=pcall(function() assert(lib.SHA256 and lib.RSA_new and lib.RSA_free and lib.BN_bin2bn and lib.BN_free and lib.RSA_set0_key and lib.RSA_verify) end)
            if available then return ffi,lib end
        end
    end
    error('crypto_unavailable')
end
function M.random(n)
    local f=assert(io.open('/dev/urandom','rb')); local s=f:read(n); f:close(); assert(s and #s==n); return s
end
local function sha(ffi,lib,s)
    local out=ffi.new('unsigned char[32]')
    assert(lib.SHA256(s,#s,out)~=nil); return ffi.string(out,32)
end
function M.sha256(s) local ffi,lib=library(); return sha(ffi,lib,s) end
function M.verifyRS256(n,e,message,signature)
    if #n<256 or #n>1024 or #e<1 or #e>8 or #signature~=#n then return false end
    local ffi,lib=library()
    local digest=sha(ffi,lib,message)
    local r=lib.RSA_new(); if r==nil then return false end
    local bn=lib.BN_bin2bn(n,#n,nil); local be=lib.BN_bin2bn(e,#e,nil)
    if bn==nil or be==nil or lib.RSA_set0_key(r,bn,be,nil)~=1 then
        if bn~=nil then lib.BN_free(bn) end; if be~=nil then lib.BN_free(be) end; lib.RSA_free(r); return false
    end
    local ok,verified=pcall(lib.RSA_verify,672,digest,#digest,signature,#signature,r)
    lib.RSA_free(r)
    return ok and verified==1
end
return M
