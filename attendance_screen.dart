// ignore_for_file: depend_on_referenced_packages
import 'dart:math';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:camera/camera.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';

const String appsScriptUrl =
    'https://script.google.com/macros/s/AKfycbyzCr17nnLr3tuRtIXSzu7FZoT0iET00RsWlA7zI-Z8JgmwQz4W39eDNOOj25O2WuOLgw/exec';

class AttendanceScreen extends StatefulWidget {
  const AttendanceScreen({super.key});

  @override
  State<AttendanceScreen> createState() => _AttendanceScreenState();
}

class _AttendanceScreenState extends State<AttendanceScreen> {
  CameraController? _cameraController;
  List<CameraDescription> _cameras = [];
  bool _isProcessing = false;
  bool _cameraReady = false;

  String _statusText = 'Camera চালু হচ্ছে...';
  Color _statusColor = Colors.grey;
  String? _matchedName;
  String? _matchedId;
  String _lastAction = '';

  List<Map<String, dynamic>> _registeredStudents = [];

  final FaceDetector _faceDetector = FaceDetector(
    options: FaceDetectorOptions(
      enableLandmarks: true,
      enableContours: true,
      performanceMode: FaceDetectorMode.fast,
    ),
  );

  @override
  void initState() {
    super.initState();
    _loadStudents();
    _initCamera();
  }

  Future<void> _loadStudents() async {
    final snapshot =
    await FirebaseFirestore.instance.collection('students').get();
    setState(() {
      _registeredStudents = snapshot.docs
          .map((doc) => doc.data())
          .where((d) => d['faceVector'] != null)
          .toList();
    });
  }

  Future<void> _initCamera() async {
    _cameras = await availableCameras();
    final front = _cameras.firstWhere(
          (c) => c.lensDirection == CameraLensDirection.front,
      orElse: () => _cameras.first,
    );

    _cameraController = CameraController(
      front,
      ResolutionPreset.medium,
      enableAudio: false,
    );

    await _cameraController!.initialize();
    if (!mounted) return;

    setState(() {
      _cameraReady = true;
      _statusText = 'Camera চালু — Scan করুন';
      _statusColor = Colors.blue;
    });

    _cameraController!.startImageStream(_processCameraImage);
  }

  Future<void> _processCameraImage(CameraImage cameraImage) async {
    if (_isProcessing || _registeredStudents.isEmpty) return;
    _isProcessing = true;

    try {
      final inputImage = _buildInputImage(cameraImage);
      if (inputImage == null) {
        _isProcessing = false;
        return;
      }

      final faces = await _faceDetector.processImage(inputImage);

      if (faces.isEmpty) {
        setState(() {
          _statusText = 'কোনো মুখ দেখা যাচ্ছে না';
          _statusColor = Colors.grey;
          _matchedName = null;
        });
        _isProcessing = false;
        return;
      }

      final face = faces.first;
      final faceVector = _extractFaceVector(face);
      final match = _findBestMatch(faceVector);

      if (match != null) {
        setState(() {
          _matchedName = match['name'];
          _matchedId = match['studentId'];
          _statusText = '✓ পাওয়া গেছে: ${match['name']}';
          _statusColor = Colors.green;
        });
      } else {
        setState(() {
          _statusText = 'মুখ পাওয়া গেছে — match হয়নি';
          _statusColor = Colors.orange;
          _matchedName = null;
        });
      }
    } catch (_) {}

    _isProcessing = false;
  }

  InputImage? _buildInputImage(CameraImage cameraImage) {
    if (_cameraController == null) return null;

    final camera = _cameraController!.description;
    final rotation =
        InputImageRotationValue.fromRawValue(camera.sensorOrientation) ??
            InputImageRotation.rotation0deg;

    final format = InputImageFormatValue.fromRawValue(cameraImage.format.raw);
    if (format == null) return null;

    final plane = cameraImage.planes.first;
    return InputImage.fromBytes(
      bytes: plane.bytes,
      metadata: InputImageMetadata(
        size: Size(
          cameraImage.width.toDouble(),
          cameraImage.height.toDouble(),
        ),
        rotation: rotation,
        format: format,
        bytesPerRow: plane.bytesPerRow,
      ),
    );
  }

  List<double> _extractFaceVector(Face face) {
    final List<double> vector = [];

    final contourTypes = [
      FaceContourType.face,
      FaceContourType.leftEye,
      FaceContourType.rightEye,
      FaceContourType.upperLipTop,
      FaceContourType.lowerLipBottom,
      FaceContourType.noseBridge,
    ];

    final boundingBox = face.boundingBox;
    final w = boundingBox.width == 0 ? 1.0 : boundingBox.width;
    final h = boundingBox.height == 0 ? 1.0 : boundingBox.height;

    for (final type in contourTypes) {
      final contour = face.contours[type];
      if (contour != null && contour.points.isNotEmpty) {
        double sumX = 0, sumY = 0;
        for (final p in contour.points) {
          sumX += p.x;
          sumY += p.y;
        }
        vector.add((sumX / contour.points.length - boundingBox.left) / w);
        vector.add((sumY / contour.points.length - boundingBox.top) / h);
      } else {
        vector.add(0.0);
        vector.add(0.0);
      }
    }

    vector.add((face.headEulerAngleX ?? 0) / 90.0);
    vector.add((face.headEulerAngleY ?? 0) / 90.0);
    vector.add((face.headEulerAngleZ ?? 0) / 90.0);

    return vector;
  }

  Map<String, dynamic>? _findBestMatch(List<double> faceVector) {
    double bestSimilarity = 0;
    Map<String, dynamic>? bestMatch;

    for (final student in _registeredStudents) {
      final storedVector = List<double>.from(student['faceVector']);
      final similarity = _cosineSimilarity(faceVector, storedVector);
      if (similarity > bestSimilarity) {
        bestSimilarity = similarity;
        bestMatch = student;
      }
    }

    return bestSimilarity >= 0.92 ? bestMatch : null;
  }

  double _cosineSimilarity(List<double> a, List<double> b) {
    if (a.length != b.length) return 0;
    double dot = 0, normA = 0, normB = 0;
    for (int i = 0; i < a.length; i++) {
      dot += a[i] * b[i];
      normA += a[i] * a[i];
      normB += b[i] * b[i];
    }
    if (normA == 0 || normB == 0) return 0;
    return dot / (sqrt(normA) * sqrt(normB));
  }

  Future<void> _markAttendance(String type) async {
    if (_matchedId == null || _matchedName == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('আগে মুখ scan করুন'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    setState(() => _statusText = 'Saving...');

    final now = DateTime.now();
    final date = DateFormat('dd/MM/yyyy').format(now);
    final time = DateFormat('hh:mm a').format(now);

    try {
      await FirebaseFirestore.instance.collection('attendance').add({
        'studentId': _matchedId,
        'name': _matchedName,
        'type': type,
        'date': date,
        'time': time,
        'timestamp': FieldValue.serverTimestamp(),
      });

      await http.post(
        Uri.parse(appsScriptUrl),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'action': 'markAttendance',
          'studentId': _matchedId,
          'name': _matchedName,
          'type': type,
          'date': date,
          'time': time,
        }),
      );

      setState(() {
        _lastAction = '$_matchedName — $type — $time';
        _statusText = '✓ $_matchedName এর $type সফলভাবে সেভ হয়েছে!';
        _statusColor = Colors.green;
        _matchedName = null;
        _matchedId = null;
      });
    } catch (e) {
      setState(() {
        _statusText = 'Error: $e';
        _statusColor = Colors.red;
      });
    }
  }

  @override
  void dispose() {
    _cameraController?.stopImageStream();
    _cameraController?.dispose();
    _faceDetector.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Attendance Scanner'),
        backgroundColor: const Color(0xFF1565C0),
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _loadStudents,
            tooltip: 'Reload students',
          )
        ],
      ),
      body: Column(
        children: [
          Expanded(
            flex: 3,
            child: _cameraReady && _cameraController != null
                ? Stack(
              fit: StackFit.expand,
              children: [
                CameraPreview(_cameraController!),
                Center(
                  child: Container(
                    width: 220,
                    height: 280,
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: _matchedName != null
                            ? Colors.green
                            : Colors.white,
                        width: 3,
                      ),
                      borderRadius: BorderRadius.circular(20),
                    ),
                  ),
                ),
              ],
            )
                : const Center(child: CircularProgressIndicator()),
          ),

          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
            color: _statusColor.withValues(alpha: 0.15),
            child: Text(
              _statusText,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: _statusColor,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),

          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Expanded(
                  child: ElevatedButton(
                    onPressed: _matchedName != null
                        ? () => _markAttendance('Entry')
                        : null,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.green,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.login),
                        SizedBox(width: 8),
                        Text('Entry', style: TextStyle(fontSize: 18)),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: ElevatedButton(
                    onPressed: _matchedName != null
                        ? () => _markAttendance('Exit')
                        : null,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.red,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.logout),
                        SizedBox(width: 8),
                        Text('Exit', style: TextStyle(fontSize: 18)),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),

          if (_lastAction.isNotEmpty)
            Container(
              margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.grey[100],
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  const Icon(Icons.check_circle, color: Colors.green, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'শেষ: $_lastAction',
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
                ],
              ),
            ),

          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              '${_registeredStudents.length} জন student registered',
              style: TextStyle(color: Colors.grey[600], fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}