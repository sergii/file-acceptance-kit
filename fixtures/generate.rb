# frozen_string_literal: true

require "digest"
require "fileutils"
require "json"
require "zlib"

module Fixtures
  extend self

  MIB = 1 << 20
  ROOT = File.expand_path("../.generated", __dir__)
  SIZES = { "boundary_minus" => -1, "boundary_exact" => 0, "boundary_plus" => 1 }.freeze
  SCALE = { "load_5" => 5 * MIB, "load_50" => 50 * MIB }.freeze

  def chunk(type, data)
    [data.bytesize, type, data, Zlib.crc32(type + data)].pack("Na4a*N")
  end

  def png(alpha: false, dimensions: 1, size: nil)
    header = [dimensions, dimensions, 8, alpha ? 6 : 2, 0, 0, 0].pack("NNCCCCC")
    pixel = [0, 30, 90, 160, (128 if alpha)].compact.pack("C*")
    data = "\x89PNG\r\n\x1a\n".b + chunk("IHDR", header)
    tail = chunk("IDAT", Zlib.deflate(pixel)) + chunk("IEND", "".b)
    if size
      # A private ancillary chunk keeps the file decodable at the exact limit.
      padding = size - data.bytesize - tail.bytesize - 12
      raise ArgumentError, "PNG limit must be at least 82 bytes" if padding.negative?

      data << chunk("paDd", "\0".b * padding)
    end
    data + tail
  end

  def jpeg(gps: false)
    # Two contrasting 8x8 blocks make a 90 degree rotation observable.
    data = [<<~HEX.delete("\n")].pack("H*")
      ffd8ffe000104a46494600010100000100010000ffdb004300080606070605080707070909080a0c140d0c0b0b0c1912130f141d1a1f1e1d1a1c1c20242e2720222c231c1c2837292c30313434341f27393d38323c2e333432
      ffdb0043010909090c0b0c180d0d1832211c213232323232323232323232323232323232323232323232323232323232323232323232323232323232323232323232323232
      ffc00011080008001003011100021101031101ffc4001500010100000000000000000000000000000507ffc40014100100000000000000000000000000000000
      ffc400160101010100000000000000000000000000070506ffc40014110100000000000000000000000000000000ffda000c03010002110311003f0092a5b72209a3d7ffd9
    HEX
    return data unless gps

    # TIFF offsets relative to the little-endian marker. IFD0 at 8, GPS at 38.
    tiff = "II".b + [42, 8, 2].pack("vVv")
    tiff << [274, 3, 1, 6, 0x8825, 4, 1, 38, 0].pack("vvVVvvVVV")
    tiff << [4, 1, 2, 2, 78, 2, 5, 3, 92, 3, 2, 2, 69, 4, 5, 3, 116, 0].pack("v" + "vvVV" * 4 + "V")
    tiff << [1, 1, 2, 1, 3, 1, 4, 1, 5, 1, 6, 1].pack("V*")
    exif = "Exif\0\0".b + tiff
    data.insert(20, [0xffe1, exif.bytesize + 2].pack("nn") + exif)
  end

  def webp
    # Constant-color VP8L bitstream, including signature and 1x1 dimensions.
    vp8l = ["2f000000000750be5a34b9ff8188e87f00"].pack("H*")
    riff = "WEBPVP8L".b + [vp8l.bytesize].pack("V") + vp8l + "\0"
    "RIFF".b + [riff.bytesize].pack("V") + riff
  end

  def pdf(pages: 1, script: false, encrypted: false, attachment: nil)
    action = " /OpenAction << /S /JavaScript /JS (void 0) >>" if script
    kids = pages.times.map { |i| "#{i + 3} 0 R" }.join(" ")
    objects = ["<< /Type /Catalog /Pages 2 0 R#{action} >>",
               "<< /Type /Pages /Count #{pages} /Kids [#{kids}] >>"]
    pages.times { objects << "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 300] /Resources << >> >>" }
    if attachment
      # Keep the standard test file intact for scanners that inspect PDF attachments.
      ref = objects.size + 1
      objects[0] = objects[0].sub(/ >>\z/, " /Names << /EmbeddedFiles << /Names [(scan.txt) #{ref} 0 R] >> >> >>")
      objects << "<< /Type /Filespec /F (scan.txt) /EF << /F #{ref + 1} 0 R >> >>"
      objects << "<< /Type /EmbeddedFile /Length #{attachment.bytesize} >>\nstream\n#{attachment}\nendstream"
    end
    if encrypted
      # Fixed Standard security dictionary for blank pages, user password "fixture".
      objects << "<< /Filter /Standard /R 3 /V 2 /Length 128 /P -3900 " \
                 "/O <18B99E59D53428FE1675805750AFC126D45489D3129FDBEFB888FDE8D6474FA0> " \
                 "/U <2EDE3A6B0F2A9E64AA5E15E2E9F1CFDD28BF4E5E4E758A4164004E56FFFA0108> >>"
      trailer = " /Encrypt #{objects.size} 0 R /ID [<1C0DC29DC3B1C3A7C287C2A4C297C2B9> <D2EDFB95086E0486D9FA5DE569EE35B7>]"
    end
    data = +"%PDF-1.4\n%\xE2\xE3\xCF\xD3\n".b
    xref = +"xref\n0 #{objects.size + 1}\n0000000000 65535 f \n"
    objects.each_with_index do |object, index|
      xref << format("%010d 00000 n \n", data.bytesize)
      data << "#{index + 1} 0 obj\n#{object}\nendobj\n"
    end
    offset = data.bytesize
    data << xref << "trailer\n<< /Size #{objects.size + 1} /Root 1 0 R#{trailer} >>\nstartxref\n#{offset}\n%%EOF\n"
  end

  def zip(name, data)
    compressor = Zlib::Deflate.new(9, -Zlib::MAX_WBITS)
    compressed = compressor.deflate(data, Zlib::FINISH)
    fields = [20, 0, 8, 0, 33, Zlib.crc32(data), compressed.bytesize, data.bytesize, name.bytesize, 0]
    local = [0x04034b50, *fields].pack("Vv5V3v2") + name + compressed
    central = [0x02014b50, 20, *fields, 0, 0, 0, 0, 0].pack("Vv6V3v5V2") + name
    local + central + [0x06054b50, 0, 0, 1, 1, central.bytesize, local.bytesize, 0].pack("Vv4V2v")
  ensure
    compressor&.close
  end

  def sized(size, format)
    return png(size: size) if format == "png"

    # Keep CSV fields short so parser field limits do not mask upload limits.
    rows, extra = (size - 10).divmod(8)
    "id,v\n1,xx" + "x" * extra + "\n" + "2,abcde\n" * rows
  end

  # Fixed 8x8 solid-color codec samples. No runtime encoder is required.
  HEIC = [<<~HEX.delete("\n")].pack("H*").freeze
    0000001c6674797068656963000000006d696631686569636d6961660000017c6d6574610000000000000021
    68646c720000000000000000706963740000000000000000000000000000000022696c6f6300000000444000
    0100010000000001a0000100000000000000360000002369696e6600000000000100000015696e6665020000
    000001000068766331000000000e7069746d000000000001000000fc69707270000000dc6970636f00000075
    687663430103700000009000000000001ef000fcfdf8f800000f03600001001840010c01ffff037000000300
    90000003000003001eba0240610001002942010103700000030090000003000003001ea020810596eaae9ae6
    e021a0c08000000c80000003008462000100064401c173c18900000013636f6c726e636c780001000d000680
    000000146973706500000000000000400000004000000028636c617000000008000000010000000800000001
    ffffffc800000002ffffffc800000002000000107069786900000000030808080000001869706d6100000000
    0000000100010581020305840000003e6d646174000000322801af05b2168734856d39cfd3769f41fa3c87ff
    fe4c0957bdb976a9f45fa164f503a05de86aa6fd8609c71031b91daedec6
  HEX
  CMYK = [<<~HEX.delete("\n")].pack("H*").freeze
    ffd8ffee000e41646f626500640000000002ffdb00430006040506050406060506070706080a100a0a09090a
    140e0f0c1017141818171416161a1d251f1a1b231c1616202c20232627292a29191f2d302d283025282928ff
    db0043010707070a080a130a0a13281a161a2828282828282828282828282828282828282828282828282828
    282828282828282828282828282828282828282828282828ffc0001408000800080401220002110103110104
    2200ffc400160001010100000000000000000000000000000708ffc400141001000000000000000000000000
    00000000ffc4001501010100000000000000000000000000000608ffc4001411010000000000000000000000
    0000000000ffda000e040100021103110400003f009d001ca45aa407ffd9
  HEX

  def small
    signature = ['X5O!P%@AP[4', '\\', 'PZX54(P^)7CC)7}', '$EICAR-', 'STANDARD-', 'ANTIVIRUS-', 'TEST-FILE!$H+H*'].join
    {
      "tiny.heic" => HEIC, "cmyk.jpg" => CMYK,
      "windows.csv" => "id,price\r\n1,5 €\r\n".encode("Windows-1252").b,
      "latin1.csv" => "id,city\r\n1,München\r\n".encode("ISO-8859-1").b,
      "rgb.png" => png, "alpha.png" => png(alpha: true),
      "photo.jpg" => jpeg, "gps.jpg" => jpeg(gps: true), "pixel.webp" => webp,
      "single.pdf" => pdf, "multi.pdf" => pdf(pages: 2),
      "encrypted.pdf" => pdf(encrypted: true), "action.pdf" => pdf(script: true),
      "bom.csv" => "\uFEFFid,name\r\n1,Київ\r\n".b,
      "import.zip" => zip("data.csv", "id,name\n1,Example\n"),
      "container.jar" => zip("META-INF/MANIFEST.MF", "Manifest-Version: 1.0\r\n\r\n"),
      "mz.bin" => "MZ".b + "\0".b * 126,
      "empty.bin" => "".b, "noise.bin" => Random.new(177).bytes(256),
      "cut.jpg" => jpeg.byteslice(0, 100), "cut.png" => png.byteslice(0, 44),
      "dimensions.png" => png(dimensions: 65_000),
      "ratio.zip" => zip("bounded.txt", "x" * MIB),
      "long_ascii.pdf" => pdf, "long_utf8.pdf" => pdf,
      "av.txt" => signature, "av.zip" => zip("scan.txt", signature), "av.pdf" => pdf(attachment: signature)
    }
  end

  def names
    small.keys + SIZES.keys + SCALE.keys
  end

  def write_file(name, data)
    flags = File::WRONLY | File::CREAT | File::TRUNC | File::NOFOLLOW
    File.open(File.join(ROOT, name), flags, 0o600) { |file| file.binmode.write(data) }
  end

  def generate(max_bytes:, format:, scale:)
    minimum = format == "png" ? 82 : 11
    raise ArgumentError, "limit must be #{minimum}..#{100 * MIB}" unless (minimum..100 * MIB).cover?(max_bytes)
    raise "unsafe output directory" if File.symlink?(ROOT)

    FileUtils.mkdir_p(ROOT)
    manifest = { max_file_bytes: max_bytes, format: format, scale: scale, fixtures: {} }
    write = lambda do |key, data, path = key, filename = nil|
      write_file(path, data)
      item = { path: path, bytes: data.bytesize, sha256: Digest::SHA256.hexdigest(data) }
      item[:upload_filename] = filename if filename
      manifest[:fixtures][key] = item
    end
    long_names = { "long_ascii.pdf" => "a" * 300 + ".pdf", "long_utf8.pdf" => "ї" * 140 + ".pdf" }
    small.each { |key, data| write.call(key, data, key, long_names[key]) }
    sizes = SIZES.transform_values { |delta| max_bytes + delta }
    if scale
      sizes.merge!(SCALE)
      100.times do |i|
        key = format("batch_%03d.%s", i + 1, format)
        write.call(key, sized(128 + i, format))
      end
    end
    sizes.each { |key, bytes| write.call(key, sized(bytes, format), "#{key}.#{format}") }
    # Retire only known outputs from other modes, preserving unrelated files.
    active = manifest[:fixtures].values.map { |item| item[:path] }
    Dir.children(ROOT).each do |name|
      next unless /\A(?:boundary_(?:minus|exact|plus)|load_(?:5|50)|batch_\d{3})\.(?:png|csv)\z/.match?(name)
      File.unlink(File.join(ROOT, name)) unless active.include?(name)
    end
    write_file("manifest.json", JSON.pretty_generate(manifest) + "\n")
    puts "Generated #{manifest[:fixtures].size} fixtures in .generated (#{format}, limit #{max_bytes}, scale #{scale})"
  end
end
