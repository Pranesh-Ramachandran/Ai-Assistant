package com.jarvis.flutter.util

object ChannelResponse {
    fun success(data: Any? = null): Map<String, Any?> {
        val res = mutableMapOf<String, Any?>("success" to true)
        if (data != null) {
            res["data"] = data
        }
        return res
    }

    fun error(code: String, message: String, details: Any? = null): Map<String, Any?> {
        return mapOf(
            "success" to false,
            "error" to mapOf(
                "code" to code,
                "message" to message,
                "details" to details
            )
        )
    }
}

