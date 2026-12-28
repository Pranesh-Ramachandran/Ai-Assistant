package com.jarvis.flutter

import com.jarvis.flutter.ContactMatcher.ContactEntry
import com.jarvis.flutter.ContactMatcher.MatchResult
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class ContactMatcherTest {
    private val sample = listOf(
        ContactEntry("Amma", "9876543210"),
        ContactEntry("Amma Work", "9876543211"),
        ContactEntry("Ramesh", "9999900001"),
        ContactEntry("Arjun", "9999900002"),
        ContactEntry("Arjun", "9999900003"),
    )

    @Test
    fun exactMatchWinsOverSubstring() {
        val res = ContactMatcher.resolve("amma", sample)
        assertTrue(res is MatchResult.Exact)
        val exact = res as MatchResult.Exact
        assertEquals("Amma", exact.contact.displayName)
        assertEquals("919876543210", exact.contact.number)
    }

    @Test
    fun aliasResolvesSavedName() {
        val res = ContactMatcher.resolve("mom", sample)
        assertTrue(res is MatchResult.Exact)
        assertEquals("Amma", (res as MatchResult.Exact).contact.displayName)
    }

    @Test
    fun singleSubstringNeverAutoSelects() {
        val res = ContactMatcher.resolve("ram", sample)
        assertTrue("Expected Ambiguous for substring 'ram', got $res", res is MatchResult.Ambiguous)
    }

    @Test
    fun multipleExactNumbersReturnAmbiguous() {
        val res = ContactMatcher.resolve("Arjun", sample)
        assertTrue(res is MatchResult.Ambiguous)
        assertEquals(2, (res as MatchResult.Ambiguous).candidates.size)
    }

    @Test
    fun missingContactReturnsNotFound() {
        val res = ContactMatcher.resolve("Unknown Person", sample)
        assertTrue(res is MatchResult.NotFound)
    }

    @Test
    fun deduplicatesSameNormalizedNumber() {
        val dupes = listOf(
            ContactEntry("Amma", "09876543210"),
            ContactEntry("Amma", "+91 98765-43210"),
        )
        val res = ContactMatcher.resolve("Amma", dupes)
        assertTrue(res is MatchResult.Exact)
        assertEquals("919876543210", (res as MatchResult.Exact).contact.number)
    }
}
