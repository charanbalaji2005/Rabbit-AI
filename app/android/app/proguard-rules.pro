# On-device LLM: the JNI library looks these up by name.
-keep class com.nexora.ai.nexora_ai.NativeLlm { *; }
-keep interface com.nexora.ai.nexora_ai.NativeLlm$TextCallback { *; }
-keep class * implements com.nexora.ai.nexora_ai.NativeLlm$TextCallback { boolean onText(byte[]); }
-keepclasseswithmembernames class * { native <methods>; }
