import Foundation

func searchContext(_ url: URL, line: Int) -> [(Int, String)] {
  guard line > 0, let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
    size < 4_000_000, let source = try? String(contentsOf: url, encoding: .utf8)
  else { return [] }
  var rows = [(Int, String)]()
  var number = 0
  source.enumerateLines { text, stop in
    number += 1
    if number >= line - 5 { rows.append((number, text)) }
    stop = number >= line + 5
  }
  return number >= line ? rows : []
}
