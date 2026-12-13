import 'package:flutter/material.dart';
import 'package:raaste/features/home/presentation/widgets/city_guides.dart';
import 'package:raaste/features/research/studio_ui.dart';

class PopularAttractionsScreen extends StatelessWidget {
  const PopularAttractionsScreen({super.key});

  @override
  Widget build(BuildContext context) => StudioPage(
    title: 'City guides',
    actions: [
      IconButton(
        tooltip: 'Photo credits',
        onPressed: () => showPhotoCredits(context),
        icon: const Icon(Icons.photo_camera_outlined),
      ),
    ],
    body: const CityGuides(full: true),
  );
}
