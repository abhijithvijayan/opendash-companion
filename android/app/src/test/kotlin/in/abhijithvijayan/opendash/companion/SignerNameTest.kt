package `in`.abhijithvijayan.opendash.companion

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class SignerNameTest {
    @Test
    fun readsTheCommonName() {
        assertEquals("Jane Developer", ApkInspector.cnOf("CN=Jane Developer,OU=Apps,O=Example,C=IN"))
    }

    @Test
    fun findsItAnywhereInTheName() {
        assertEquals("Example Apps", ApkInspector.cnOf("C=US,O=Example,CN=Example Apps"))
    }

    @Test
    fun keepsAnEscapedComma() {
        assertEquals("Example, Inc.", ApkInspector.cnOf("CN=Example\\, Inc.,O=Example"))
    }

    @Test
    fun nullWithoutOne() {
        assertNull(ApkInspector.cnOf("O=Example,C=IN"))
        assertNull(ApkInspector.cnOf("CN=,O=Example"))
    }
}
