use std::collections::HashMap;

/// Counts words.
fn count<'a>(text: &'a str) -> HashMap<&'a str, usize> {
    let mut map = HashMap::new();
    for w in text.split_whitespace() {
        *map.entry(w).or_insert(0) += 1;
    }
    map
}

fn main() {
    let m = count("a b a");
    println!("{:?}", m.get("a"));
}
