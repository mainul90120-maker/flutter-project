import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_storage/firebase_storage.dart';

class RegistrationScreen extends StatefulWidget {
  const RegistrationScreen({super.key});

  @override
  State<RegistrationScreen> createState() => _RegistrationScreenState();
}

class _RegistrationScreenState extends State<RegistrationScreen> {
  final _nameController = TextEditingController();
  final _idController = TextEditingController();
  final _classController = TextEditingController();

  File? _selectedImage;
  bool _faceDetected = false;
  bool _isLoading = false;
  List<double>? _faceContours;

  final FaceDetector _faceDetector = FaceDetector(
    options: FaceDetectorOptions(
      enableContours: true,
      enableLandmarks: true,
      enableClassification: true,
      performanceMode: FaceDetectorMode.accurate,
    ),
  );

  Future<void> _pickImage() async {
    final picker = ImagePicker();
    final picked = await picker.pickImage(
      source: ImageSource.camera,
      preferredCameraDevice: CameraDevice.front,
      imageQuality: 85,
    );
    if (picked == null) return;

    setState(() {
      _selectedImage = File(picked.path);
      _faceDetected = false;
      _faceContours = null;
    });

    await _detectFace(File(picked.path));
  }

  Future<void> _detectFace(File imageFile) async {
    setState(() => _isLoading = true);

    try {
      final inputImage = InputImage.fromFile(imageFile);
      final faces = await _faceDetector.processImage(inputImage);

      if (faces.isEmpty) {
        _showSnack('কোনো মুখ পাওয়া যায়নি। আবার চেষ্টা করুন।', isError: true);
        setState(() {
          _faceDetected = false;
          _isLoading = false;
        });
        return;
      }

      if (faces.length > 1) {
        _showSnack('একজনের বেশি মুখ দেখা যাচ্ছে। একা ছবি তুলুন।', isError: true);
        setState(() {
          _faceDetected = false;
          _isLoading = false;
        });
        return;
      }

      final face = faces.first;
      final contourList = _extractFaceVector(face);

      setState(() {
        _faceDetected = true;
        _faceContours = contourList;
        _isLoading = false;
      });
      _showSnack('✓ মুখ সফলভাবে সনাক্ত হয়েছে!');
    } catch (e) {
      setState(() => _isLoading = false);
      _showSnack('Error: $e', isError: true);
    }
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

  Future<void> _registerStudent() async {
    if (_nameController.text.trim().isEmpty) {
      _showSnack('নাম দিন', isError: true);
      return;
    }
    if (_idController.text.trim().isEmpty) {
      _showSnack('Student ID দিন', isError: true);
      return;
    }
    if (_selectedImage == null || !_faceDetected || _faceContours == null) {
      _showSnack('প্রথমে ছবি তুলুন এবং face detect করুন', isError: true);
      return;
    }

    setState(() => _isLoading = true);

    try {
      final studentId = _idController.text.trim();

      final storageRef =
      FirebaseStorage.instance.ref().child('students/$studentId.jpg');
      await storageRef.putFile(_selectedImage!);
      final imageUrl = await storageRef.getDownloadURL();

      await FirebaseFirestore.instance
          .collection('students')
          .doc(studentId)
          .set({
        'name': _nameController.text.trim(),
        'studentId': studentId,
        'class': _classController.text.trim(),
        'imageUrl': imageUrl,
        'faceVector': _faceContours,
        'registeredAt': FieldValue.serverTimestamp(),
      });

      _showSnack('✓ ${_nameController.text} সফলভাবে register হয়েছে!');

      _nameController.clear();
      _idController.clear();
      _classController.clear();
      setState(() {
        _selectedImage = null;
        _faceDetected = false;
        _faceContours = null;
      });
    } catch (e) {
      _showSnack('Error: $e', isError: true);
    } finally {
      setState(() => _isLoading = false);
    }
  }

  void _showSnack(String msg, {bool isError = false}) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: isError ? Colors.red : Colors.green,
    ));
  }

  @override
  void dispose() {
    _faceDetector.close();
    _nameController.dispose();
    _idController.dispose();
    _classController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Student Registration'),
        backgroundColor: const Color(0xFF1565C0),
        foregroundColor: Colors.white,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            GestureDetector(
              onTap: _pickImage,
              child: Container(
                width: 160,
                height: 160,
                decoration: BoxDecoration(
                  color: Colors.grey[200],
                  borderRadius: BorderRadius.circular(80),
                  border: Border.all(
                    color: _faceDetected
                        ? Colors.green
                        : const Color(0xFF1565C0),
                    width: 3,
                  ),
                ),
                child: _selectedImage != null
                    ? ClipRRect(
                  borderRadius: BorderRadius.circular(80),
                  child: Image.file(_selectedImage!, fit: BoxFit.cover),
                )
                    : const Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.camera_alt,
                        size: 48, color: Color(0xFF1565C0)),
                    SizedBox(height: 8),
                    Text('ছবি তুলুন',
                        style: TextStyle(color: Color(0xFF1565C0))),
                  ],
                ),
              ),
            ),

            if (_faceDetected)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.check_circle, color: Colors.green, size: 20),
                    SizedBox(width: 4),
                    Text('Face detected',
                        style: TextStyle(color: Colors.green)),
                  ],
                ),
              ),

            const SizedBox(height: 24),

            TextField(
              controller: _nameController,
              decoration: const InputDecoration(
                labelText: 'Student এর নাম',
                prefixIcon: Icon(Icons.person),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _idController,
              decoration: const InputDecoration(
                labelText: 'Student ID',
                prefixIcon: Icon(Icons.badge),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _classController,
              decoration: const InputDecoration(
                labelText: 'Class',
                prefixIcon: Icon(Icons.class_),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 24),

            SizedBox(
              width: double.infinity,
              height: 52,
              child: ElevatedButton(
                onPressed: _isLoading ? null : _registerStudent,
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF1565C0),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                  child: _isLoading
                      ? const CircularProgressIndicator(
                    color: Colors.white,
                  )
                      : const Text(
                    'Register করুন',
                    style: TextStyle(
                      fontSize: 18,
                    ),
                  )
              ),
            ),
          ],
        ),
      ),
    );
  }
}