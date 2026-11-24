///|
priv enum ResponseState {
  Start
  Word
  Quoted
  Literal
  QuotedLiteral
}

///|
/// NUT 2.8.4 parseconf response profile. Unlike parse_line's UTF-8 utility
/// profile, libupsclient consumes bytes and reports discarded characters.
/// Limits are parseconf defaults: 32 arguments and 512 bytes per word.
fn parse_response(bytes : Bytes) -> (Array[String], String) {
  let out : Array[String] = []
  let diagnostics = StringBuilder()
  let mut word = StringBuilder()
  let mut length = 0
  let finish = () => {
    if out.length() < 32 {
      out.push(word.to_string())
    }
    word = StringBuilder()
    length = 0
  }
  let append = (byte : Byte) => {
    let value = byte.to_int()
    if value < 32 || value > 127 {
      // Linux amd64 and Darwin arm64 default to signed char, as the fixed
      // reference build does. Keep the promoted unsigned diagnostic value.
      let hex = (if value > 127 { value - 256 } else { value })
        .reinterpret_as_uint()
        .to_string(radix=16)
      diagnostics.write_string("addchar: discarding invalid character (0x")
      if hex.length() < 2 {
        diagnostics.write_char('0')
      }
      diagnostics.write_string(hex)
      diagnostics.write_string(")!\n")
    } else if length < 512 {
      word.write_char(value.unsafe_to_char())
      length += 1
    }
  }
  let mut state = ResponseState::Start
  for byte in bytes {
    // pconf_line receives a C string; data after NUL is not parsed.
    if byte == b'\x00' {
      break
    }
    let whitespace = byte == b' ' ||
      byte == b'\t' ||
      byte == b'\r' ||
      byte == b'\x0b' ||
      byte == b'\x0c'
    match state {
      Start => {
        if byte == b'\n' || byte == b'#' {
          break
        }
        if whitespace {
          continue
        }
        if byte == b'\\' {
          state = Literal
        } else if byte == b'"' {
          state = Quoted
        } else {
          append(byte)
          if byte == b'=' {
            finish()
          } else {
            state = Word
          }
        }
      }
      Word => {
        if byte == b'\n' || byte == b'#' {
          finish()
          break
        }
        if whitespace {
          finish()
          state = Start
        } else if byte == b'=' {
          finish()
          append(byte)
          finish()
          state = Start
        } else if byte == b'\\' {
          state = Literal
        } else {
          append(byte)
        }
      }
      Quoted => {
        // pconf_line returns the partial tokens on an unescaped # in quotes;
        // upscli_get/list do not query pconf_parse_error afterwards.
        if byte == b'#' {
          finish()
          break
        }
        if byte == b'"' {
          finish()
          state = Start
        } else if byte == b'\\' {
          state = QuotedLiteral
        } else {
          append(byte)
        }
      }
      Literal => {
        if byte != b'\n' {
          append(byte)
        }
        state = Word
      }
      QuotedLiteral => {
        if byte != b'\n' {
          append(byte)
        }
        state = Quoted
      }
    }
  }
  if length > 0 {
    finish()
  }
  (out, diagnostics.to_string())
}
