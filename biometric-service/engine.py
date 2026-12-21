import cv2
import numpy as np
from insightface.app import FaceAnalysis


class BiometricEngine:
    def __init__(self):
        print("[BiometricEngine] Initializing InsightFace (buffalo_l)...")
        self.app = FaceAnalysis(name='buffalo_l', providers=['CPUExecutionProvider'])
        self.app.prepare(ctx_id=0, det_size=(640, 640))
        print("[BiometricEngine] Model loaded successfully.")

    def _decode_image(self, image_bytes: bytes):
        try:
            nparr = np.frombuffer(image_bytes, np.uint8)
            img = cv2.imdecode(nparr, cv2.IMREAD_COLOR)
            return img
        except Exception as e:
            print(f"[BiometricEngine] Decode error: {type(e).__name__}")
            return None

    @staticmethod
    def _face_area(face) -> float:
        x1, y1, x2, y2 = face.bbox[:4]
        return max(0.0, float(x2 - x1)) * max(0.0, float(y2 - y1))

    @staticmethod
    def _assess_face_metrics(img: np.ndarray, face) -> dict:
        h, w = img.shape[:2]
        x1 = max(0, min(w - 1, int(face.bbox[0])))
        y1 = max(0, min(h - 1, int(face.bbox[1])))
        x2 = max(x1 + 1, min(w, int(face.bbox[2])))
        y2 = max(y1 + 1, min(h, int(face.bbox[3])))
        crop = img[y1:y2, x1:x2]

        det_score = max(0.0, min(1.0, float(getattr(face, 'det_score', 0.85))))
        if crop.size == 0:
            return {"quality": 0.0, "liveness_passive": 0.0, "sharpness": 0.0, "det_score": round(det_score, 3)}

        gray = cv2.cvtColor(crop, cv2.COLOR_BGR2GRAY)
        lap_var = float(cv2.Laplacian(gray, cv2.CV_64F).var())
        sharpness = max(0.0, min(1.0, lap_var / 140.0))

        # Screen-glare / flat-spoof heuristic: clipped highlights & washed-out saturation.
        hsv = cv2.cvtColor(crop, cv2.COLOR_BGR2HSV)
        glare_mask = (hsv[:, :, 1] < 22) & (hsv[:, :, 2] > 242)
        glare_ratio = float(np.mean(glare_mask))
        # Dynamic range in luminance avoids flat uniformly lit printed spoofs.
        luma_std = float(np.std(gray))
        contrast_norm = max(0.0, min(1.0, luma_std / 48.0))

        quality = max(0.0, min(1.0, 0.55 * det_score + 0.35 * sharpness + 0.10 * contrast_norm))
        liveness_passive = max(
            0.0,
            min(
                0.999,
                0.40 * sharpness + 0.30 * det_score + 0.15 * contrast_norm + 0.15 * (1.0 - min(1.0, glare_ratio * 3.0)),
            ),
        )
        return {
            "quality": round(quality, 3),
            "liveness_passive": round(liveness_passive, 3),
            "sharpness": round(sharpness, 3),
            "det_score": round(det_score, 3),
        }

    def verify(self, img1_bytes: bytes, img2_bytes: bytes) -> dict:
        img1 = self._decode_image(img1_bytes)
        img2 = self._decode_image(img2_bytes)

        if img1 is None or img2 is None:
            return {"error": "Invalid image data - could not decode", "match": False, "score": 0.0}

        faces1 = self.app.get(img1)
        faces2 = self.app.get(img2)

        if not faces1 or not faces2:
            return {
                "error": "Face not detected in one or both images",
                "match": False,
                "score": 0.0,
                "faces_detected": [len(faces1), len(faces2)],
            }

        face1 = sorted(faces1, key=self._face_area, reverse=True)[0]
        face2 = sorted(faces2, key=self._face_area, reverse=True)[0]

        metrics1 = self._assess_face_metrics(img1, face1)
        metrics2 = self._assess_face_metrics(img2, face2)

        embedding1 = face1.embedding
        embedding2 = face2.embedding
        denom = float(np.linalg.norm(embedding1) * np.linalg.norm(embedding2))
        similarity = float(np.dot(embedding1, embedding2) / denom) if denom > 0 else 0.0
        score = float(max(0.0, min(1.0, similarity)))
        threshold = 0.4

        norm2 = np.linalg.norm(embedding2)
        unit_emb2 = (embedding2 / norm2) if norm2 > 0 else embedding2
        return {
            "match": score > threshold,
            "score": round(score, 4),
            "threshold": threshold,
            "faces_detected": [len(faces1), len(faces2)],
            "image1_quality": metrics1["quality"],
            "image2_quality": metrics2["quality"],
            "liveness_score": metrics1["liveness_passive"],
            "image1_metrics": metrics1,
            "image2_metrics": metrics2,
            "embedding2": [round(float(v), 6) for v in unit_emb2.tolist()],
        }
