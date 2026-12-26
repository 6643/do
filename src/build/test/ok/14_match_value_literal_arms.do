test "match value literal arms" {
    value u8 = 2
    actual u8 = match value {
        1 => 10
        2 => @eq(value, 2) -> 20
        _ => 30
    }
    if @eq(actual, 20) {
    } else {
        empty [u8] = .{}
        index usize = 0
        _ = @get(empty, index)
    }
    return
}

test "match statement selects one arm" {
    value u8 = 1
    empty [u8] = .{}
    index usize = 0
    match value {
        1 => return
        _ => _ = @get(empty, index)
    }
}

is_match(value u8, wanted u8) -> bool {
    return @eq(value, wanted)
}

test "match statement calls a named predicate with environment" {
    value u8 = 2
    empty [u8] = .{}
    index usize = 0
    match value {
        is_match(2) -> return
        _ => _ = @get(empty, index)
    }
}
