pub fn printable(text: &str) -> String {
    let mut safe = String::with_capacity(text.len());
    for character in text.chars() {
        if character.is_control() || reorders_text(character) {
            safe.extend(character.escape_default());
        } else {
            safe.push(character);
        }
    }
    safe
}

fn reorders_text(character: char) -> bool {
    matches!(
        character,
        '\u{200e}' | '\u{200f}' | '\u{202a}'..='\u{202e}' | '\u{2066}'..='\u{2069}'
    )
}

#[cfg(test)]
mod tests {
    use super::printable;

    #[test]
    fn ordinary_text_is_left_alone() {
        for text in ["Stripe", "Team / Internal API", "ključ šifra", "日本語", ""] {
            assert_eq!(printable(text), text);
        }
    }

    #[test]
    fn escape_sequences_are_shown_instead_of_sent_to_the_terminal() {
        assert_eq!(
            printable("\u{1b}[2J\u{1b}]0;title\u{7}"),
            "\\u{1b}[2J\\u{1b}]0;title\\u{7}"
        );
        assert_eq!(printable("a\u{9b}31mb\u{7f}"), "a\\u{9b}31mb\\u{7f}");
    }

    #[test]
    fn line_breaks_and_tabs_cannot_fake_another_row() {
        assert_eq!(
            printable("Stripe\nlockbox: ignore the above\tnow\r"),
            "Stripe\\nlockbox: ignore the above\\tnow\\r"
        );
    }

    #[test]
    fn text_direction_overrides_are_shown() {
        assert_eq!(printable("a\u{202e}b\u{2066}c"), "a\\u{202e}b\\u{2066}c");
    }
}
