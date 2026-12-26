package ro.speosilex.speleoloc

import android.webkit.WebViewClient
import java.lang.reflect.InvocationTargetException
import java.lang.reflect.Method
import java.lang.reflect.Modifier
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.mockito.Mockito.mock
import org.mockito.Mockito.mockingDetails
import org.mockito.Mockito.verifyNoInteractions

/**
 * The guard stands in front of the webview plugin's own client, so a method
 * it does not pass on is a callback the plugin never gets, with nothing to
 * show for it. The methods are read from the platform the app is compiled
 * against: one added by a newer Android fails here.
 *
 * Run with `android/gradlew -p android :app:testDebugUnitTest`.
 */
class CrashGuardWebViewClientTest {
    private val platformMethods: List<Method> =
        WebViewClient::class.java.declaredMethods.filter {
            Modifier.isPublic(it.modifiers) && !Modifier.isStatic(it.modifiers) && !it.isSynthetic
        }

    private val passedOn = platformMethods.filter { it.name != "onRenderProcessGone" }

    @Test
    fun everyMethodOfThePlatformIsOverridden() {
        assertTrue("the platform's methods were read", platformMethods.size > 20)
        val missing = platformMethods.filter { method ->
            runCatching {
                CrashGuardWebViewClient::class.java
                    .getDeclaredMethod(method.name, *method.parameterTypes)
            }.isFailure
        }
        assertEquals(emptyList<Method>(), missing)
    }

    @Test
    fun everyCallReachesTheClientBehindIt() {
        for (method in passedOn) {
            val inner = mock(WebViewClient::class.java)
            val guard = CrashGuardWebViewClient(inner) {
                throw AssertionError("$method was taken for a dead renderer")
            }
            val arguments = argumentsFor(method)

            try {
                method.invoke(guard, *arguments)
            } catch (e: InvocationTargetException) {
                throw AssertionError("$method threw", e.targetException)
            }

            val calls = mockingDetails(inner).invocations.toList()
            assertEquals("calls made for $method", 1, calls.size)
            assertEquals(method, calls.single().method)
            assertEquals(arguments.toList(), calls.single().arguments.toList())
        }
    }

    @Test
    fun whatTheClientBehindItAnswersIsReturned() {
        for (method in passedOn.filter { it.returnType == Boolean::class.javaPrimitiveType }) {
            val inner = mock(WebViewClient::class.java) { true }
            val arguments = argumentsFor(method)
            assertEquals("$method", true, method.invoke(CrashGuardWebViewClient(inner) {}, *arguments))
        }
    }

    @Test
    fun aDeadRendererIsHandledAndReported() {
        val inner = mock(WebViewClient::class.java)
        var reported = 0
        val guard = CrashGuardWebViewClient(inner) { reported++ }

        assertTrue(guard.onRenderProcessGone(null, null))

        assertEquals(1, reported)
        verifyNoInteractions(inner)
    }

    /**
     * Told apart by position wherever the type allows it, so that two passed
     * on in the wrong order show; the rest are platform objects a JVM test
     * cannot make.
     */
    private fun argumentsFor(method: Method): Array<Any?> =
        Array(method.parameterCount) { i ->
            when (method.parameterTypes[i]) {
                Int::class.javaPrimitiveType -> i
                Float::class.javaPrimitiveType -> i + 0.5f
                Boolean::class.javaPrimitiveType -> true
                String::class.java -> "text $i"
                else -> null
            }
        }
}
