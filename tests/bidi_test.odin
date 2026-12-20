package tests

import "core:testing"
import "../src/uni"

@(test)
bidi_plain_text_is_untouched :: proc(t: ^testing.T) {
	testing.expect_value(t, uni.visual("Hola ñandú 123"), "Hola ñandú 123")
}

@(test)
bidi_hebrew_is_reversed :: proc(t: ^testing.T) {
	testing.expect_value(t, uni.visual("שלום"), "םולש")
}

@(test)
bidi_numbers_keep_their_order_inside_rtl :: proc(t: ^testing.T) {
	// logical: shalom 123 -> visual (left to right): 123 then the reversed word
	testing.expect_value(t, uni.visual("שלום 123"), "123 םולש")
}

@(test)
bidi_latin_run_inside_hebrew_keeps_its_direction :: proc(t: ^testing.T) {
	testing.expect_value(t, uni.visual("אב Hello גד"), "דג Hello בא")
}

@(test)
arabic_letters_join :: proc(t: ^testing.T) {
	// beh beh -> initial + final in logical order; drawn left to right they are reversed: final, initial
	testing.expect_value(t, uni.visual("بب"), "ﺐﺑ")
	// a lone letter keeps its isolated form
	testing.expect_value(t, uni.visual("ب"), "ﺏ")
}

@(test)
arabic_lam_alef_ligature :: proc(t: ^testing.T) {
	testing.expect_value(t, uni.visual("لا"), "ﻻ")
}

@(test)
brackets_are_mirrored_in_rtl :: proc(t: ^testing.T) {
	testing.expect_value(t, uni.visual("א(ב)"), "(ב)א")
}
