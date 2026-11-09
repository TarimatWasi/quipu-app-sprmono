import java.nio.charset.StandardCharsets;
import org.springframework.security.crypto.bcrypt.BCrypt;

/** TAR-335: local fixture utility; reads stdin and emits only a BCrypt hash. */
class FixturePassword {
  public static void main(String[] args) throws Exception {
    String password = new String(System.in.readAllBytes(), StandardCharsets.UTF_8).strip();
    if (password.length() < 16 || password.length() > 64) {
      throw new IllegalArgumentException("Invalid synthetic password length");
    }
    System.out.println(BCrypt.hashpw(password, BCrypt.gensalt(10)));
  }
}
