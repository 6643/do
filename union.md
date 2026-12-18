// tag + payload

// u8 is tag type
// (value) is tag value
// only has tag
ByteKind u8 = ByteSpace(1) | ByteDigit(2) | ByteLetter(3)

// <list<u8>> is payload type
Message = Quit | Text<list<u8>> | Binary<list<u8>> | TcpAddr<IpSocketAddress>

// 无载荷
// 单载荷
// 多载荷
E = A | B<i32> | C<i32, i64>

//可否选号
SimPickPhone u8 = No(0) | Yes<list<text>>(1)

match e{
A => print("A")

}
