package io.github.felipedpmedeiros.edgejevification

internal class AiHostException(
    val code: String,
    override val message: String,
    cause: Throwable? = null,
) : Exception(message, cause)
