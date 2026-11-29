#include <jni.h>
#include <cstddef>
#include <cstring>
#include <string>
#include <vector>
#include "node.h"

extern "C" JNIEXPORT jint JNICALL
Java_org_whatstickers_studio_NodeRuntime_startNode(JNIEnv *env, jobject, jobjectArray arguments) {
    const jsize count = env->GetArrayLength(arguments);
    std::vector<std::string> values;
    values.reserve(static_cast<std::size_t>(count));
    std::size_t bufferSize = 0;

    for (jsize i = 0; i < count; ++i) {
        auto argument = static_cast<jstring>(env->GetObjectArrayElement(arguments, i));
        const char *characters = env->GetStringUTFChars(argument, nullptr);
        if (characters == nullptr) return 1;
        values.emplace_back(characters);
        bufferSize += values.back().size() + 1;
        env->ReleaseStringUTFChars(argument, characters);
        env->DeleteLocalRef(argument);
    }

    std::vector<char> argumentBuffer(bufferSize);
    std::vector<char *> argv;
    argv.reserve(values.size());
    std::size_t offset = 0;
    for (const auto &value : values) {
        char *argument = argumentBuffer.data() + offset;
        std::memcpy(argument, value.c_str(), value.size() + 1);
        argv.push_back(argument);
        offset += value.size() + 1;
    }
    return static_cast<jint>(node::Start(static_cast<int>(count), argv.data()));
}
