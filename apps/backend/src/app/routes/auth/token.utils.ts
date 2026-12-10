import * as jwt from 'jsonwebtoken';
import { getJwtSecret } from '../../config';

const generateToken = (id: number): string =>
  jwt.sign({ user: { id } }, getJwtSecret(), {
    expiresIn: '60d',
  });

export default generateToken;
