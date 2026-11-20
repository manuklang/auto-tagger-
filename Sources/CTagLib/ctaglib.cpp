#include "ctaglib.h"

#include <taglib/fileref.h>
#include <taglib/tfile.h>
#include <taglib/tpropertymap.h>
#include <taglib/tvariant.h>
#include <taglib/tstring.h>
#include <taglib/tstringlist.h>
#include <taglib/tbytevector.h>
#include <taglib/audioproperties.h>

#include <cstdlib>
#include <cstring>

struct ctl_handle {
    TagLib::FileRef ref;
    explicit ctl_handle(const char *path) : ref(path) {}
};

static char *dup_string(const TagLib::String &s) {
    std::string utf8 = s.to8Bit(true);
    char *out = static_cast<char *>(std::malloc(utf8.size() + 1));
    if (!out) return nullptr;
    std::memcpy(out, utf8.c_str(), utf8.size() + 1);
    return out;
}

ctl_handle *ctl_open(const char *path) {
    if (!path) return nullptr;
    ctl_handle *h = new ctl_handle(path);
    if (h->ref.isNull() || !h->ref.file() || !h->ref.file()->isValid()) {
        delete h;
        return nullptr;
    }
    return h;
}

int ctl_audio_length_ms(ctl_handle *handle) {
    if (!handle) return -1;
    TagLib::AudioProperties *p = handle->ref.audioProperties();
    return p ? p->lengthInMilliseconds() : -1;
}

void ctl_close(ctl_handle *handle) { delete handle; }

char *ctl_get(ctl_handle *handle, const char *key) {
    if (!handle || !key) return nullptr;
    TagLib::PropertyMap props = handle->ref.file()->properties();
    auto it = props.find(TagLib::String(key, TagLib::String::UTF8));
    if (it == props.end() || it->second.isEmpty()) return nullptr;
    return dup_string(it->second.front());
}

void ctl_set(ctl_handle *handle, const char *key, const char *value) {
    if (!handle || !key) return;
    TagLib::String k(key, TagLib::String::UTF8);
    TagLib::PropertyMap props = handle->ref.file()->properties();
    props.erase(k);
    if (value) {
        props.insert(k, TagLib::StringList(TagLib::String(value, TagLib::String::UTF8)));
    }
    handle->ref.file()->setProperties(props);
}

unsigned char *ctl_get_cover(ctl_handle *handle, size_t *len) {
    if (len) *len = 0;
    if (!handle) return nullptr;
    auto pictures = handle->ref.file()->complexProperties("PICTURE");
    if (pictures.isEmpty()) return nullptr;
    TagLib::ByteVector data = pictures.front().value("data").toByteVector();
    if (data.isEmpty()) return nullptr;
    unsigned char *out = static_cast<unsigned char *>(std::malloc(data.size()));
    if (!out) return nullptr;
    std::memcpy(out, data.data(), data.size());
    if (len) *len = data.size();
    return out;
}

void ctl_set_cover(ctl_handle *handle, const unsigned char *data, size_t len, const char *mime) {
    if (!handle) return;
    TagLib::List<TagLib::VariantMap> pictures;
    if (data && len > 0) {
        TagLib::VariantMap pic;
        pic["data"] = TagLib::ByteVector(reinterpret_cast<const char *>(data), static_cast<unsigned int>(len));
        pic["mimeType"] = TagLib::String(mime ? mime : "image/jpeg");
        pic["pictureType"] = TagLib::String("Front Cover");
        pic["description"] = TagLib::String("");
        pictures.append(pic);
    }
    handle->ref.file()->setComplexProperties("PICTURE", pictures);
}

bool ctl_save(ctl_handle *handle) {
    if (!handle) return false;
    return handle->ref.file()->save();
}
