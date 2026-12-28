package com.jarvis.flutter

import com.jarvis.flutter.HandsFreeParser.DraftDecision
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class HandsFreeConfirmationTest {
    @Test
    fun noDontSendItCancels() {
        assertTrue(HandsFreeParser.isNo("no, don't send it"))
        assertTrue(HandsFreeParser.isNo("No don't send"))
        assertTrue(HandsFreeParser.isNo("no, cancel it"))
        assertTrue(HandsFreeParser.isNo("do not send it"))
        assertEquals(DraftDecision.CANCEL, HandsFreeParser.evaluateDraftReply("on my way", "no, don't send it"))
    }

    @Test
    fun unclearAnswerRepromptsWithoutDroppingDraft() {
        assertEquals(DraftDecision.REPROMPT_CONFIRM, HandsFreeParser.evaluateDraftReply("on my way", "uh maybe"))
        assertEquals(DraftDecision.REPROMPT_CONFIRM, HandsFreeParser.evaluateDraftReply("on my way", "what did you say"))
    }

    @Test
    fun yesConfirmsSend() {
        assertEquals(DraftDecision.SEND, HandsFreeParser.evaluateDraftReply("on my way", "yes send it"))
        assertEquals(DraftDecision.SEND, HandsFreeParser.evaluateDraftReply("on my way", "yes"))
    }

    @Test
    fun controlCommandsDoNotBecomeMessageBody() {
        assertEquals(DraftDecision.CANCEL, HandsFreeParser.evaluateDraftReply("", "cancel"))
        assertEquals(DraftDecision.CONTROL_WHILE_AWAITING_BODY, HandsFreeParser.evaluateDraftReply("", "pause"))
        assertEquals(DraftDecision.CONTROL_WHILE_AWAITING_BODY, HandsFreeParser.evaluateDraftReply("", "next"))
        assertEquals(DraftDecision.CONTROL_WHILE_AWAITING_BODY, HandsFreeParser.evaluateDraftReply("", "previous"))
        assertEquals(DraftDecision.CONTROL_WHILE_AWAITING_BODY, HandsFreeParser.evaluateDraftReply("", "volume up"))
        assertEquals(DraftDecision.CONTROL_WHILE_AWAITING_BODY, HandsFreeParser.evaluateDraftReply("", "volume down"))
        assertEquals(DraftDecision.CONTROL_WHILE_AWAITING_BODY, HandsFreeParser.evaluateDraftReply("", "hands free off"))
    }

    @Test
    fun normalSentenceBecomesMessageBody() {
        assertFalse(HandsFreeParser.isControlCommand("I am on my way"))
        assertEquals(DraftDecision.SET_BODY, HandsFreeParser.evaluateDraftReply("", "I am on my way"))
        assertEquals(DraftDecision.SET_BODY, HandsFreeParser.evaluateDraftReply("", "reached home safely"))
    }
}
