// Sony Camera Remote SDK bridge — see mc_sony.h. Built with -DMC_HAVE_CRSDK=1 only when the SDK is on this Mac.
#include "mc_sony.h"
#include <string.h>

#if MC_HAVE_CRSDK
#include <atomic>
#include <stdio.h>
#include "CameraRemote_SDK.h"
#include "IDeviceCallback.h"
#include "ICrCameraObjectInfo.h"
#include "CrDeviceProperty.h"
#include "CrCommandData.h"

namespace SDK = SCRSDK;

static const CrInt32u kCodes[MC_SONY_NPARAM] = {
    SDK::CrDeviceProperty_ExposureProgramMode,
    SDK::CrDeviceProperty_FNumber,
    SDK::CrDeviceProperty_IsoSensitivity,
    SDK::CrDeviceProperty_ShutterSpeed,
    SDK::CrDeviceProperty_WhiteBalance,
    SDK::CrDeviceProperty_Colortemp,
    SDK::CrDeviceProperty_WhiteBalanceTint,
    SDK::CrDeviceProperty_RecordingState,
};

namespace {
struct Callback : public SDK::IDeviceCallback {
    std::atomic<int> state{0};
    void OnConnected(SDK::DeviceConnectionVersioin) override { state = 1; }
    void OnDisconnected(CrInt32u error) override { state = error ? -(int)error : -1; }
    void OnError(CrInt32u error) override { if (state.load() != 1) state = -(int)error; }
};

struct Device {
    bool used = false;
    SDK::CrDeviceHandle handle = 0;
    SDK::ICrCameraObjectInfo *info = nullptr;
    Callback *cb = nullptr;
    SDK::CrDataType types[MC_SONY_NPARAM] = {};
};

const int kMaxDevices = 16;
Device devices[kMaxDevices];
SDK::ICrEnumCameraObjectInfo *lastSearch = nullptr;
int ready = -1;   // -1 not tried, 0 failed, 1 ok

void idOf(const SDK::ICrCameraObjectInfo *c, char *out, size_t cap) {
    if (c->GetIPAddressChar() && c->GetIPAddressCharSize() > 0) {
        snprintf(out, cap, "%.*s", (int)c->GetIPAddressCharSize(), c->GetIPAddressChar());
        return;
    }
    size_t n = 0;
    out[0] = 0;
    for (CrInt32u i = 0; i < c->GetIdSize() && n + 3 < cap; i++) n += snprintf(out + n, cap - n, "%02x", c->GetId()[i]);
}

const SDK::ICrCameraObjectInfo *find(const char *id) {
    if (!lastSearch || !id) return nullptr;
    char buf[64];
    for (CrInt32u i = 0; i < lastSearch->GetCount(); i++) {
        auto c = lastSearch->GetCameraObjectInfo(i);
        idOf(c, buf, sizeof buf);
        if (strcmp(buf, id) == 0) return c;
    }
    return nullptr;
}

Device *dev(int h) { return h >= 0 && h < kMaxDevices && devices[h].used ? &devices[h] : nullptr; }

int elementSize(CrInt32u type) {
    switch (type & 0x0F) { case 1: return 1; case 2: return 2; case 3: return 4; case 4: return 8; default: return 0; }
}

int64_t element(const CrInt8u *p, int size, bool sgn) {
    switch (size) {
    case 1: { uint8_t v; memcpy(&v, p, 1); return sgn ? (int64_t)(int8_t)v : v; }
    case 2: { uint16_t v; memcpy(&v, p, 2); return sgn ? (int64_t)(int16_t)v : v; }
    case 4: { uint32_t v; memcpy(&v, p, 4); return sgn ? (int64_t)(int32_t)v : v; }
    default: { int64_t v; memcpy(&v, p, 8); return v; }
    }
}

int64_t signedCurrent(CrInt64u v, int size, bool sgn) {
    if (!sgn) return (int64_t)v;
    switch (size) { case 1: return (int8_t)v; case 2: return (int16_t)v; case 4: return (int32_t)v; default: return (int64_t)v; }
}
} // namespace

extern "C" int mc_sony_available(void) {
    if (ready < 0) ready = SDK::Init() ? 1 : 0;
    return ready;
}

extern "C" int mc_sony_search(mc_sony_found *out, int max) {
    if (!mc_sony_available()) return 0;
    if (lastSearch) { lastSearch->Release(); lastSearch = nullptr; }
    if (SDK::EnumCameraObjects(&lastSearch, 3) != SDK::CrError_None || !lastSearch) { lastSearch = nullptr; return 0; }
    int n = 0;
    for (CrInt32u i = 0; i < lastSearch->GetCount() && n < max; i++, n++) {
        auto c = lastSearch->GetCameraObjectInfo(i);
        mc_sony_found &f = out[n];
        memset(&f, 0, sizeof f);
        snprintf(f.name, sizeof f.name, "%.*s", (int)c->GetNameSize(), c->GetName());
        snprintf(f.model, sizeof f.model, "%.*s", (int)c->GetModelSize(), c->GetModel());
        snprintf(f.connection, sizeof f.connection, "%s", c->GetConnectionTypeName() ? c->GetConnectionTypeName() : "");
        idOf(c, f.id, sizeof f.id);
        f.ssh = c->GetSSHsupport() == SDK::CrSSHsupport_ON;
    }
    return n;
}

extern "C" int mc_sony_fingerprint(const char *id, char *out, int cap) {
    auto c = find(id);
    if (!c || cap < 2) return 0;
    char buf[256] = {0};
    CrInt32u len = 0;
    if (SDK::GetFingerprint(const_cast<SDK::ICrCameraObjectInfo *>(c), buf, &len) != SDK::CrError_None) return 0;
    snprintf(out, cap, "%.*s", (int)len, buf);
    return 1;
}

extern "C" int mc_sony_connect(const char *id, const char *password, const char *fingerprint) {
    auto c = find(id);
    if (!c) return -1;
    int h = 0;
    while (h < kMaxDevices && devices[h].used) h++;
    if (h == kMaxDevices) return -1;
    Device &d = devices[h];
    // Own copy: the search list is released on the next search.
    d.info = SDK::CreateCameraObjectInfo(c->GetName(), c->GetModel(), c->GetUsbPid(), c->GetIdType(), c->GetIdSize(), c->GetId(),
                                         c->GetConnectionTypeName(), c->GetAdaptorName(), c->GetPairingNecessity(), c->GetSSHsupport());
    if (!d.info) return -1;
    d.cb = new Callback();
    bool ssh = c->GetSSHsupport() == SDK::CrSSHsupport_ON;
    CrInt32u fpLen = ssh && fingerprint ? (CrInt32u)strlen(fingerprint) : 0;
    auto err = SDK::Connect(d.info, d.cb, &d.handle, SDK::CrSdkControlMode_Remote, SDK::CrReconnecting_ON,
                            ssh ? "admin" : nullptr, ssh ? password : nullptr, ssh ? fingerprint : nullptr, fpLen);
    if (err != SDK::CrError_None) {
        d.info->Release(); d.info = nullptr;
        delete d.cb; d.cb = nullptr;
        return -1;
    }
    d.used = true;
    return h;
}

extern "C" int mc_sony_state(int h) {
    Device *d = dev(h);
    return d ? d->cb->state.load() : -1;
}

extern "C" void mc_sony_disconnect(int h) {
    Device *d = dev(h);
    if (!d) return;
    SDK::Disconnect(d->handle);
    SDK::ReleaseDevice(d->handle);   // no callbacks after this returns
    d->info->Release();
    delete d->cb;
    *d = Device();
}

extern "C" int mc_sony_read(int h, mc_sony_prop out[MC_SONY_NPARAM]) {
    Device *d = dev(h);
    if (!d || d->cb->state.load() != 1) return 0;
    for (int i = 0; i < MC_SONY_NPARAM; i++) out[i].present = 0;
    SDK::CrDeviceProperty *props = nullptr;
    CrInt32 n = 0;
    CrInt32u codes[MC_SONY_NPARAM];
    memcpy(codes, kCodes, sizeof codes);
    if (SDK::GetSelectDeviceProperties(d->handle, MC_SONY_NPARAM, codes, &props, &n) != SDK::CrError_None || !props) return 0;
    for (CrInt32 k = 0; k < n; k++) {
        SDK::CrDeviceProperty &p = props[k];
        int i = 0;
        while (i < MC_SONY_NPARAM && kCodes[i] != p.GetCode()) i++;
        if (i == MC_SONY_NPARAM || p.GetPropertyEnableFlag() == SDK::CrEnableValue_NotSupported) continue;
        mc_sony_prop &o = out[i];
        CrInt32u type = p.GetValueType();
        d->types[i] = (SDK::CrDataType)type;
        int size = elementSize(type);
        bool sgn = type & SDK::CrDataType_SignBit;
        o.present = 1;
        o.writable = p.IsSetEnableCurrentValue();
        o.is_signed = sgn;
        o.current = signedCurrent(p.GetCurrentValue(), size, sgn);
        o.count = 0;
        if (!size || !p.GetValues()) continue;
        int count = (int)(p.GetValueSize() / size);
        if ((type & SDK::CrDataType_RangeBit) && count >= 3) {   // min, max, step
            int64_t lo = element(p.GetValues(), size, sgn), hi = element(p.GetValues() + size, size, sgn);
            int64_t step = element(p.GetValues() + 2 * size, size, sgn);
            if (step <= 0) step = 1;
            for (int64_t v = lo; v <= hi && o.count < MC_SONY_MAXVALUES; v += step) o.values[o.count++] = v;
        } else {
            for (int j = 0; j < count && o.count < MC_SONY_MAXVALUES; j++) o.values[o.count++] = element(p.GetValues() + j * size, size, sgn);
        }
    }
    SDK::ReleaseDeviceProperties(d->handle, props);
    return 1;
}

extern "C" int mc_sony_set(int h, int param, int64_t value) {
    Device *d = dev(h);
    if (!d || param < 0 || param >= MC_SONY_NPARAM || !d->types[param]) return 0;
    SDK::CrDeviceProperty p;
    p.SetCode(kCodes[param]);
    p.SetCurrentValue((CrInt64u)value);
    p.SetValueType(d->types[param]);
    return SDK::SetDeviceProperty(d->handle, &p) == SDK::CrError_None;
}

extern "C" int mc_sony_record_toggle(int h) {
    Device *d = dev(h);
    if (!d) return 0;
    SDK::SendCommand(d->handle, SDK::CrCommandId_MovieRecord, SDK::CrCommandParam_Down);
    return SDK::SendCommand(d->handle, SDK::CrCommandId_MovieRecord, SDK::CrCommandParam_Up) == SDK::CrError_None;
}

extern "C" int mc_sony_awb_push(int h) {
    Device *d = dev(h);
    if (!d) return 0;
    SDK::CrDeviceProperty p;
    p.SetCode(SDK::CrDeviceProperty_AWB);
    p.SetValueType(SDK::CrDataType_UInt16Array);
    p.SetCurrentValue(SDK::CrAWB_Down);
    SDK::SetDeviceProperty(d->handle, &p);
    p.SetCurrentValue(SDK::CrAWB_Up);
    return SDK::SetDeviceProperty(d->handle, &p) == SDK::CrError_None;
}

#else  // no SDK on this Mac

extern "C" int mc_sony_available(void) { return 0; }
extern "C" int mc_sony_search(mc_sony_found *, int) { return 0; }
extern "C" int mc_sony_fingerprint(const char *, char *, int) { return 0; }
extern "C" int mc_sony_connect(const char *, const char *, const char *) { return -1; }
extern "C" int mc_sony_state(int) { return -1; }
extern "C" void mc_sony_disconnect(int) {}
extern "C" int mc_sony_read(int, mc_sony_prop *) { return 0; }
extern "C" int mc_sony_set(int, int, int64_t) { return 0; }
extern "C" int mc_sony_record_toggle(int) { return 0; }
extern "C" int mc_sony_awb_push(int) { return 0; }

#endif
