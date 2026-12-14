package io.shopflow.ci

import org.junit.Test

import static org.junit.Assert.assertEquals
import static org.junit.Assert.assertFalse
import static org.junit.Assert.assertNull
import static org.junit.Assert.assertTrue

class ReleaseTagTest {

    @Test
    void parsesReleasePleaseTags() {
        ReleaseTag tag = ReleaseTag.parse('orders-v1.4.0')
        assertEquals('orders', tag.component)
        assertEquals('1.4.0', tag.version)
        assertEquals('1.4.0', tag.imageTag)
        assertEquals('orders-v1.4.0', tag.toString())
    }

    @Test
    void keepsHyphenatedComponents() {
        ReleaseTag tag = ReleaseTag.parse('payment-gateway-v10.0.12')
        assertEquals('payment-gateway', tag.component)
        assertEquals('10.0.12', tag.version)
    }

    @Test
    void trimsSurroundingWhitespace() {
        assertEquals('catalog', ReleaseTag.parse(' catalog-v0.1.0\n').component)
    }

    @Test
    void rejectsTagsOutsideTheConvention() {
        ['', 'v1.2.3', 'orders', 'orders-1.2.3', 'orders-v1.2', 'orders-v1.2.3-rc.1', 'orders-v01.2.3',
         'Orders-v1.2.3', '-v1.2.3', 'orders-v1.2.3+build', 'orders_v1.2.3', 'orders--v1.2.3'].each { String name ->
            assertNull("'${name}' should be rejected", ReleaseTag.parse(name))
        }
        assertNull(ReleaseTag.parse(null))
    }

    @Test
    void distinguishesServicesFromOtherComponents() {
        List<String> services = ['catalog', 'gateway', 'inventory', 'orders']
        assertTrue(ReleaseTag.parse('inventory-v2.0.0').isServiceOf(services))
        assertFalse(ReleaseTag.parse('platform-v1.0.0').isServiceOf(services))
        assertFalse(ReleaseTag.parse('orders-v1.0.0').isServiceOf(null))
    }
}
