import 'dart:typed_data';

/// The node that holds the cave's walls.
const String wallsNodeName = 'walls';

const int _magic = 0x46546c67; // glTF
const int _version = 2;
const int _jsonType = 0x4e4f534a; // JSON
const int _binaryType = 0x004e4942; // BIN
const int _headerBytes = 12;
const int _chunkHeaderBytes = 8;

/// A binary glTF of [json] and one binary chunk holding [parts] end to end.
/// The parts' lengths must add up to a multiple of four.
Uint8List assembleGlb(List<int> json, List<Uint8List> parts) {
  final jsonBytes = (json.length + 3) & ~3;
  final binaryBytes = parts.fold(0, (sum, part) => sum + part.length);
  const jsonStart = _headerBytes + _chunkHeaderBytes;
  final binaryStart = jsonStart + jsonBytes + _chunkHeaderBytes;
  final glb = Uint8List(binaryStart + binaryBytes);
  final words = ByteData.sublistView(glb);
  void word(int at, int value) => words.setUint32(at, value, Endian.little);

  word(0, _magic);
  word(4, _version);
  word(8, glb.length);
  word(12, jsonBytes);
  word(16, _jsonType);
  glb
    ..setAll(jsonStart, json)
    // Padded with spaces, which JSON allows behind its end.
    ..fillRange(jsonStart + json.length, jsonStart + jsonBytes, 0x20);
  word(jsonStart + jsonBytes, binaryBytes);
  word(jsonStart + jsonBytes + 4, _binaryType);
  var at = binaryStart;
  for (final part in parts) {
    glb.setAll(at, part);
    at += part.length;
  }
  return glb;
}

/// The two chunks of a file [assembleGlb] made, as views. Throws a
/// [FormatException] for anything else.
({Uint8List json, Uint8List binary}) splitGlb(Uint8List glb) {
  const jsonStart = _headerBytes + _chunkHeaderBytes;
  final words = ByteData.sublistView(glb);
  int word(int at) => words.getUint32(at, Endian.little);

  if (glb.length < jsonStart ||
      word(0) != _magic ||
      word(4) != _version ||
      word(8) != glb.length ||
      word(16) != _jsonType) {
    throw const FormatException('not a binary glTF');
  }
  final jsonEnd = jsonStart + word(12);
  final binaryStart = jsonEnd + _chunkHeaderBytes;
  if (binaryStart > glb.length ||
      word(jsonEnd) != glb.length - binaryStart ||
      word(jsonEnd + 4) != _binaryType) {
    throw const FormatException('not one JSON and one binary chunk');
  }
  return (
    json: Uint8List.sublistView(glb, jsonStart, jsonEnd),
    binary: Uint8List.sublistView(glb, binaryStart),
  );
}
