package com.jarvis.flutter

import com.jarvis.flutter.HandsFreeParser.Cmd
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class HandsFreeParserTest {
    @Test
    fun chainedOpenAndMessagePreservesAndInsideBody() {
        val cmds = HandsFreeParser.parseAll("open whatsapp and message amma saying reached and safe")
        assertEquals(
            listOf(Cmd.Open("whatsapp"), Cmd.Message("amma", "reached and safe")),
            cmds
        )
    }

    @Test
    fun chainedOpenAndMessageSimple() {
        val cmds = HandsFreeParser.parseAll("open whatsapp and message amma saying reached")
        assertEquals(
            listOf(Cmd.Open("whatsapp"), Cmd.Message("amma", "reached")),
            cmds
        )
    }

    @Test
    fun messageWithoutSayingMatchesRealContacts() {
        val contacts = listOf("Amma", "Amma Home", "Ravi Kumar")
        val cmds = HandsFreeParser.parseAll("message amma I am on the way", contacts)
        assertEquals(listOf(Cmd.Message("amma", "i am on the way")), cmds)

        val multi = HandsFreeParser.parseAll("message ravi kumar reaching in 5 minutes", contacts)
        assertEquals(listOf(Cmd.Message("ravi kumar", "reaching in 5 minutes")), multi)
    }

    @Test
    fun messageWithoutKnownContactDoesNotGuessBody() {
        val cmd = HandsFreeParser.parse("message stranger I am on the way", listOf("Amma"))
        assertEquals(Cmd.Message("stranger i am on the way", ""), cmd)
    }

    @Test
    fun playSomethingInBackgroundDoesNotTreatBackgroundAsApp() {
        assertEquals(Cmd.Media("play"), HandsFreeParser.parse("play something in the background"))
        assertEquals(Cmd.Play("rahman", null), HandsFreeParser.parse("play rahman in the background"))
        assertEquals(Cmd.Play("believer", "bitchord"), HandsFreeParser.parse("play believer on bitchord"))
    }

    @Test
    fun mediaAndVolumeControls() {
        assertEquals(Cmd.Media("next"), HandsFreeParser.parse("next"))
        assertEquals(Cmd.Media("previous"), HandsFreeParser.parse("previous"))
        assertEquals(Cmd.Media("volume_up"), HandsFreeParser.parse("volume up"))
        assertEquals(Cmd.Media("volume_down"), HandsFreeParser.parse("volume down"))
        assertEquals(Cmd.Media("volume_up"), HandsFreeParser.parse("turn volume up"))
        assertEquals(Cmd.Media("volume_down"), HandsFreeParser.parse("lower the volume"))
    }

    @Test
    fun timerCommandsParseDurationsAndLabels() {
        assertEquals(listOf(Cmd.SetTimer(300)), HandsFreeParser.parseAll("set a timer for 5 minutes"))
        assertEquals(listOf(Cmd.SetTimer(90)), HandsFreeParser.parseAll("set a timer for 1 minute and 30 seconds"))
        assertEquals(listOf(Cmd.SetTimer(120, "tea")), HandsFreeParser.parseAll("set a timer for 2 minutes for tea"))
        assertEquals(listOf(Cmd.SetTimer(600)), HandsFreeParser.parseAll("set a 10 minute timer"))
        assertEquals(listOf(Cmd.SetTimer(3600)), HandsFreeParser.parseAll("timer for an hour"))
    }

    @Test
    fun unknownPhraseReturnsNull() {
        assertNull(HandsFreeParser.parse("how is the weather today"))
    }
}
