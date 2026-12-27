// Préréglages du filtre « Couleurs en jeu » (voir ToonParams dans toon_shader.h). misc[3] (profondeur dispo) est rempli à l'exécution.
// Ctrl+Option+C passe au style suivant ; le style choisi est mémorisé (colors.conf).
#pragma once
static const char *kToonPresetNames[]   = { "couleurs d'origine", "HD", "éclatant", "cartoon", "noir et blanc", "sépia", "doux et lumineux" };
static const char *kToonPresetNamesEN[] = { "original colours", "HD", "vivid", "cartoon", "black and white", "sepia", "soft glow" };
static const ToonParams kToonPresets[] = {
    // 0 : identique au jeu
    { { 0, 1, 0.03f, 0.001f }, { 0, 0, 0, 0 }, { 0, 0, 10, 0 }, { 0, 0.15f, 0, 0.004f } },
    // 1 : HD — netteté adaptative limitée aux contours, profondeur (ombres de contact), contraste franc, couleurs justes
    { { 0, 1, 0.03f, 0.001f }, { 0.75f, 0.2f, 0.2f, 0.05f }, { 0, 0.24f, 4, 0 }, { 0, 0.15f, 0.04f, 0.004f } },
    // 2 : éclatant — pas de contours, couleurs vives et chaudes, image nette
    { { 0, 1, 0.03f, 0.001f }, { 0.5f, 0.45f, 0.12f, 0.2f }, { 0, 0.3f, 10, 0 }, { 0, 0.15f, 0.1f, 0.004f } },
    // 3 : cartoon — contours fins colorés, netteté, couleurs chaudes et vives, ombres de contact
    { { 0.8f, 1, 0.03f, 0.001f }, { 0.6f, 0.35f, 0.15f, 0.35f }, { 0, 0.45f, 10, 0 }, { 0.08f, 0.3f, 0.08f, 0.004f } },
    // 4 : noir et blanc — film argentique : net, contrasté, ombres de contact, léger vignettage
    { { 0, 1, 0.03f, 0.001f }, { 0.6f, 0, 0.4f, 0 }, { 0, 0.4f, 10, 0 }, { 0, 0.15f, 0, 0.004f }, { 1, 0, 0.35f, 0.03f } },
    // 5 : sépia — photo ancienne : virage brun/crème, contraste doux, noirs relevés, vignettage marqué
    { { 0, 1, 0.03f, 0.001f }, { 0.4f, 0, 0.25f, 0 }, { 0, 0.3f, 10, 0 }, { 0, 0.15f, 0, 0.004f }, { 0, 1, 0.5f, 0.07f } },
    // 6 : doux et lumineux — rendu réaliste discret : léger halo autour des zones claires, netteté douce, couleurs justes
    { { 0, 1, 0.03f, 0.001f }, { 0.4f, 0.15f, 0.08f, 0.1f }, { 0, 0.35f, 10, 0 }, { 0, 0.15f, 0.02f, 0.004f }, { 0, 0, 0.15f, 0 }, { 0.35f, 0.7f, 20, 0 } },
};
static const int kToonPresetCount = sizeof(kToonPresets) / sizeof(kToonPresets[0]);
