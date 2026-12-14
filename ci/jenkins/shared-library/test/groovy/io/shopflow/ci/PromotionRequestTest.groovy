package io.shopflow.ci

import org.junit.Test

import static org.junit.Assert.assertEquals
import static org.junit.Assert.assertNull
import static org.junit.Assert.assertTrue

class PromotionRequestTest {

    private static final String SHA = 'sha-0123456789abcdef0123456789abcdef01234567'

    @Test
    void releaseToProdHasDeterministicBranchAndTitle() {
        PromotionRequest request = new PromotionRequest('prod', '1.4.0', ['orders'])
        assertNull(request.validationError())
        assertEquals('promote/prod-orders-1.4.0', request.branch)
        assertEquals('chore(release): promote orders 1.4.0 to prod', request.title)
    }

    @Test
    void servicesAreSortedAndDeduplicated() {
        PromotionRequest request = new PromotionRequest('dev', SHA, ['orders', 'catalog', 'orders'])
        assertEquals(['catalog', 'orders'], request.services)
        assertEquals('promote/dev-catalog-orders-sha-0123456789ab', request.branch)
        assertEquals("chore(release): promote catalog, orders ${SHA} to dev".toString(), request.title)
    }

    @Test
    void refusesMutableOrMalformedTags() {
        ['latest', 'main', 'v1.2.3', '1.2', 'sha-abc', 'SHA-0123456789abcdef0123456789abcdef01234567', '', null].each { String tag ->
            String error = new PromotionRequest('prod', tag, ['orders']).validationError()
            assertTrue("tag '${tag}' should be refused", error?.startsWith('tag refusé'))
        }
    }

    @Test
    void refusesInvalidEnvironmentsAndServices() {
        assertTrue(new PromotionRequest('Prod', '1.0.0', ['orders']).validationError().startsWith('environnement'))
        assertTrue(new PromotionRequest(null, '1.0.0', ['orders']).validationError().startsWith('environnement'))
        assertEquals('aucun service à promouvoir', new PromotionRequest('prod', '1.0.0', []).validationError())
        assertEquals('aucun service à promouvoir', new PromotionRequest('prod', '1.0.0', null).validationError())
        assertTrue(new PromotionRequest('prod', '1.0.0', ['../etc']).validationError().startsWith('nom de service'))
    }
}
