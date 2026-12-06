from datetime import date

from django.contrib.auth.models import User
from django.test import TestCase

from users.models import UserProfileExample

class UserTestCase(TestCase):
    """Tests for the user profile model."""

    def test_create_user_profile(self):
        """Verify that a user profile is correctly created."""
        user = User.objects.create_user(
            username="user_test_case",
            password="test_password",
        )

        profile = UserProfileExample.objects.create(
            user=user,
            phone_number="88999999999",
            address="Test Address",
            birth_date=date(2000, 1, 1),
        )

        self.assertEqual(profile.user.username, "user_test_case")
        self.assertEqual(profile.phone_number, "88999999999")
        self.assertEqual(profile.address, "Test Address")
        self.assertEqual(profile.birth_date, date(2000, 1, 1))
