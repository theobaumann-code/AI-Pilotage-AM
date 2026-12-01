require "zlib"

# Minimal .xlsx (Office Open XML) writer, with no gem: a few sheets of strings and numbers, a bold header, frozen first
# row, column widths and number formats - enough for the app's exports that should open straight into Excel.
#
#   xlsx = XlsxWriter.new
#   xlsx.sheet("Répartition", widths: [30, 12]) do |s|
#     s.header([ "Nom", "ARR (€)" ])
#     s.row([ "Alice", 12_000.5 ], styles: [ nil, :eur ])
#     s.row([ "Total", 12_000.5 ], bold: true, styles: [ nil, :eur ])
#   end
#   send_data xlsx.to_s, filename: "x.xlsx", type: XlsxWriter::MIME
class XlsxWriter
  MIME = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet".freeze

  # Cell styles (cellXfs index). Each has a bold twin right after it: index + 1.
  STYLES = { text: 0, int: 2, eur: 4, pct: 6 }.freeze

  class Sheet
    attr_reader :name, :widths, :rows

    def initialize(name, widths)
      @name = name
      @widths = widths
      @rows = []
    end

    def header(values)
      row(values, bold: true)
    end

    # values: strings, numbers or nil (empty cell). styles: one of STYLES' keys per column (default :text for
    # strings, :int for numbers).
    def row(values, bold: false, styles: [])
      @rows << values.each_with_index.map do |value, i|
        style = styles[i] || (value.is_a?(Numeric) ? :int : :text)
        [ value, STYLES.fetch(style) + (bold ? 1 : 0) ]
      end
    end
  end

  def initialize
    @sheets = []
  end

  def sheet(name, widths: [])
    sheet = Sheet.new(name.to_s.gsub(%r{[\[\]:*?/\\]}, " ")[0, 31], widths)
    yield sheet
    @sheets << sheet
    sheet
  end

  def to_s
    files = {
      "[Content_Types].xml" => content_types,
      "_rels/.rels" => root_rels,
      "xl/workbook.xml" => workbook,
      "xl/_rels/workbook.xml.rels" => workbook_rels,
      "xl/styles.xml" => styles
    }
    @sheets.each_with_index { |sheet, i| files["xl/worksheets/sheet#{i + 1}.xml"] = sheet_xml(sheet) }
    zip(files)
  end

  private

  XML_HEAD = %(<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n).freeze
  MAIN_NS = "http://schemas.openxmlformats.org/spreadsheetml/2006/main".freeze
  REL_NS = "http://schemas.openxmlformats.org/officeDocument/2006/relationships".freeze

  def esc(value)
    value.to_s.encode(xml: :text).gsub(/[\u0000-\u0008\u000B\u000C\u000E-\u001F]/, "")
  end

  def content_types
    sheets = @sheets.each_index.map do |i|
      %(<Override PartName="/xl/worksheets/sheet#{i + 1}.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>)
    end.join
    XML_HEAD + %(<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">) +
      %(<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>) +
      %(<Default Extension="xml" ContentType="application/xml"/>) +
      %(<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>) +
      %(<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>) +
      sheets + %(</Types>)
  end

  def root_rels
    XML_HEAD + %(<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">) +
      %(<Relationship Id="rId1" Type="#{REL_NS}/officeDocument" Target="xl/workbook.xml"/></Relationships>)
  end

  def workbook
    sheets = @sheets.each_with_index.map { |s, i| %(<sheet name="#{esc(s.name)}" sheetId="#{i + 1}" r:id="rId#{i + 1}"/>) }.join
    XML_HEAD + %(<workbook xmlns="#{MAIN_NS}" xmlns:r="#{REL_NS}"><sheets>#{sheets}</sheets></workbook>)
  end

  def workbook_rels
    rels = @sheets.each_index.map do |i|
      %(<Relationship Id="rId#{i + 1}" Type="#{REL_NS}/worksheet" Target="worksheets/sheet#{i + 1}.xml"/>)
    end
    rels << %(<Relationship Id="rId#{@sheets.size + 1}" Type="#{REL_NS}/styles" Target="styles.xml"/>)
    XML_HEAD + %(<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">#{rels.join}</Relationships>)
  end

  # Number formats: 3 = "#,##0", 4 = "#,##0.00" (built in); 164 = euros, 165 = percentage with one decimal.
  def styles
    xfs = [ [ 0, 0 ], [ 0, 1 ], [ 3, 0 ], [ 3, 1 ], [ 164, 0 ], [ 164, 1 ], [ 165, 0 ], [ 165, 1 ] ].map do |fmt, font|
      %(<xf numFmtId="#{fmt}" fontId="#{font}" fillId="0" borderId="0" xfId="0"#{' applyNumberFormat="1"' if fmt > 0}#{' applyFont="1"' if font > 0}/>)
    end.join
    XML_HEAD + %(<styleSheet xmlns="#{MAIN_NS}">) +
      %(<numFmts count="2"><numFmt numFmtId="164" formatCode="#,##0 &quot;€&quot;"/><numFmt numFmtId="165" formatCode="0.0 %"/></numFmts>) +
      %(<fonts count="2"><font><sz val="11"/><name val="Calibri"/></font><font><b/><sz val="11"/><name val="Calibri"/></font></fonts>) +
      %(<fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills>) +
      %(<borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>) +
      %(<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>) +
      %(<cellXfs count="8">#{xfs}</cellXfs>) +
      %(<cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>) +
      %(</styleSheet>)
  end

  def column_name(index)
    name = +""
    index += 1
    while index > 0
      index, rem = (index - 1).divmod(26)
      name.prepend((65 + rem).chr)
    end
    name
  end

  def sheet_xml(sheet)
    cols = sheet.widths.each_with_index.map { |w, i| %(<col min="#{i + 1}" max="#{i + 1}" width="#{w}" customWidth="1"/>) }.join
    rows = sheet.rows.each_with_index.map do |cells, r|
      xml = cells.each_with_index.map do |(value, style), c|
        ref = "#{column_name(c)}#{r + 1}"
        if value.nil?
          %(<c r="#{ref}" s="#{style}"/>)
        elsif value.is_a?(Numeric)
          %(<c r="#{ref}" s="#{style}"><v>#{value.to_f.finite? ? value : 0}</v></c>)
        else
          %(<c r="#{ref}" s="#{style}" t="inlineStr"><is><t xml:space="preserve">#{esc(value)}</t></is></c>)
        end
      end.join
      %(<row r="#{r + 1}">#{xml}</row>)
    end.join
    XML_HEAD + %(<worksheet xmlns="#{MAIN_NS}" xmlns:r="#{REL_NS}">) +
      %(<sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews>) +
      (cols.empty? ? "" : "<cols>#{cols}</cols>") + %(<sheetData>#{rows}</sheetData></worksheet>)
  end

  # A zip archive (deflated entries, UTF-8 names) - what an .xlsx file is.
  def zip(files)
    out = String.new(encoding: Encoding::BINARY)
    central = String.new(encoding: Encoding::BINARY)
    files.each do |name, content|
      data = content.b
      crc = Zlib.crc32(data)
      deflater = Zlib::Deflate.new(Zlib::DEFAULT_COMPRESSION, -Zlib::MAX_WBITS)
      packed = deflater.deflate(data, Zlib::FINISH)
      deflater.close
      name_bytes = name.b
      offset = out.bytesize
      # version, flags (bit 11: UTF-8 names), method 8 (deflate), time, date, crc, sizes, name length, extra length
      out << [ 0x04034b50, 20, 0x0800, 8, 0, 0x21, crc, packed.bytesize, data.bytesize, name_bytes.bytesize, 0 ].pack("VvvvvvVVVvv")
      out << name_bytes << packed
      central << [ 0x02014b50, 20, 20, 0x0800, 8, 0, 0x21, crc, packed.bytesize, data.bytesize, name_bytes.bytesize, 0, 0, 0, 0, 0, offset ]
        .pack("VvvvvvvVVVvvvvvVV")
      central << name_bytes
    end
    out << central
    out << [ 0x06054b50, 0, 0, files.size, files.size, central.bytesize, out.bytesize - central.bytesize, 0 ].pack("VvvvvVVv")
    out
  end
end
