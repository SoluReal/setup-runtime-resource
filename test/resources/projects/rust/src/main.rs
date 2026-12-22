fn greeting(number: u32) -> String {
    format!("Hello from Rust {}!", itoa::Buffer::new().format(number))
}

fn main() {
    println!("{}", greeting(1));
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn greets() {
        assert_eq!(greeting(1), "Hello from Rust 1!");
    }
}
